/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT MODULES / SUBWORKFLOWS / FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
include { softwareVersionsToYAML } from '../subworkflows/nf-core/utils_nfcore_pipeline'
include { PREFLIGHT              } from '../modules/local/preflight'
include { BASE                   } from '../modules/local/base'
include { TRIAGE                 } from '../subworkflows/local/triage'
include { READ                   } from '../subworkflows/local/read'
include { JUDGE_PAGE             } from '../subworkflows/local/judge'
include { FINISH                 } from '../subworkflows/local/finish'
include { TRIAGE_SCREEN          } from '../modules/local/triage_screen'
include { TRIAGE_CHECK           } from '../modules/local/triage_check'
include { ASK_BATCH              } from '../modules/local/ask_batch'
include { RUN_STATUS             } from '../modules/local/run_status'
include { checkRows; checkSite; checkScreenServer; roleProcesses; simpleName; moduleName; secretDefined; runId; atlasHead; sha256Hex; genesSummary; sharedBaseWarning; failedGenesWarning; checkOutdir; checkCuratorVersion; readCuratorRecord } from '../subworkflows/local/utils_nfcore_gene-literature-curation_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    RUN MAIN WORKFLOW
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow GENE_LITERATURE_CURATION {

    take:
    ch_samplesheet // channel: [ meta, state ], one per gene
    outdir

    main:

    def ch_versions = channel.empty()
    def sheet_done = null       // set once by a subscribe below, read by onComplete
    def packaged_done = new java.util.concurrent.CopyOnWriteArrayList()   // each gene whose PACKAGE has emitted, as it does
    def nothing_done = null     // genes with no paper to read
    // (an earlier run's genes.tsv and failed_tasks.tsv are deleted in main.nf, before the schemas are checked)

    // The atlas is made absolute once, with symbolic links resolved (the path a container binds), and passed
    // everywhere as a value, never staged.
    def atlas      = file(params.atlas, checkIfExists: true).toRealPath().toString()
    def atlas_head = atlasHead(atlas)
    // The curator recorded in this --outdir by the last run whose start-up checks passed there (null when there is no
    // record), read before this run can write a new one
    def version_file = file("${outdir}/pipeline_info/curator_version.txt")
    def earlier_curator = readCuratorRecord(version_file)
    def run_id     = runId(params.run_id, workflow.sessionId)
    log.info "run id: ${run_id}"

    // The answer cache is created here, on the host, before the first task: a container engine binds it into every
    // task, and one given a missing source folder refuses to start the task (or creates it owned by root). It is named
    // by its real path, the one nextflow.config binds.
    def answer_cache_dir = file(params.answer_cache ?: "${outdir}/answer-cache")
    answer_cache_dir.mkdirs()
    def answer_cache = answer_cache_dir.toRealPath().toString()

    //
    // PREFLIGHT: the atlas resolves every gene, the site is checked; nothing else starts before it succeeds
    //
    PREFLIGHT(
        atlas,
        file(params.site_config, checkIfExists: true),
        ch_samplesheet.map { meta, _state -> meta.typed }.collect(),
        params.triage_shadow
    )

    // The labels each model process declares (module.nf), which decide where a role's process may run. Nextflow lists a
    // process under its module's own name, whatever name it is included as
    def all_processes = nextflow.script.ScriptMeta.allProcesses()
    def modelLabels = roleProcesses().values().flatten().collect { x -> simpleName(x) }.unique().collectEntries { name ->
        [ name, all_processes.find { p -> p.name == moduleName(name) }.getProcessConfig().getLabels() ]
    }

    // The checks that need preflight.json, then one BASE per gene
    def resumed = workflow.resume
    def started = workflow.start.withOffsetSameInstant(java.time.ZoneOffset.UTC).format(java.time.format.DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'"))
    def ch_checked = ch_samplesheet
        .collect(flat: false)
        .map { rows -> [ rows ] }
        .combine(PREFLIGHT.out.json)
        .combine(PREFLIGHT.out.curator_version)
        .flatMap { rows, preflight, curator_file ->
            def curator_text = curator_file.text
            def checked = checkRows(rows, preflight, run_id, atlas, params.allow_multi_gene_runs)
            if (checked.error) {
                throw new nextflow.exception.AbortOperationException(checked.error)
            }
            // after the rows: a claude_code role placed under a non-local executor or a container, or a
            // key that is not a defined secret, stops the run before any gene process (BASE) starts
            def refusal = checkSite(preflight, modelLabels, nextflow.Global.session.config, 'CHDATLAS_GENE_LITERATURE_CURATION:GENE_LITERATURE_CURATION', { name -> secretDefined(name) }, System.getenv('NXF_EXECUTOR'))
            if (refusal) {
                throw new nextflow.exception.AbortOperationException(refusal)
            }
            def screen = checkScreenServer(preflight, checked.rows, resumed)
            if (screen.error) {
                throw new nextflow.exception.AbortOperationException(screen.error)
            }
            if (screen.warning) {
                log.warn screen.warning
            }
            // a -resume reuses tasks an earlier curator ran: refused when the record names another curator, or is missing
            def mixed = checkCuratorVersion(earlier_curator, curator_text, resumed)
            if (mixed) {
                throw new nextflow.exception.AbortOperationException(mixed)
            }
            // last, so a run these checks refuse moves nothing: what --outdir already holds for these genes is
            // refused, or on a -resume moved aside (never deleted)
            def held = checkOutdir(checked.rows.collect { row -> row[0].gene }, outdir, resumed, started)
            if (held.error) {
                throw new nextflow.exception.AbortOperationException(held.error)
            }
            held.moved.each { pair ->
                log.warn "moved ${pair[0]} (an earlier attempt's results) to ${pair[1]}; this run publishes its own"
            }
            // the record of this run's curator is written only once every check has passed, so a refused run leaves the earlier one
            version_file.parent.mkdirs()
            version_file.text = curator_text
            checked.rows
        }

    BASE(ch_checked.map { meta, _state -> meta }, atlas, atlas_head ?: '')

    // meta.base is the sha256 of base.json's bytes (the atlas's HEAD commit, the digests of the gene's three files and of
    // every text folder), and meta is an input of every later task: any new atlas commit changes the cache key of every
    // task of every gene, so a resume re-runs them all from the first one.
    // Rows are [ meta, base.json, state ]; BASE does not carry the sheet's state, so it is joined back by gene.
    def ch_based = BASE.out.base
        .map { meta, base -> [ meta.gene, meta + [ base: sha256Hex(base) ], base ] }
        .join(ch_checked.map { meta, state -> [ meta.gene, state ] })
        .map { _gene, meta, base, state -> [ meta, base, state ] }

    //
    // The route of each gene: a new search starts at TRIAGE; start_at batch starts at READ.
    //
    def routed = ch_based.map { meta, _base, state -> [ meta, state ] }.branch { meta, _state ->
        triage: meta.start_at == 'search'
        read: true
    }
    def site_config  = file(params.site_config, checkIfExists: true)

    TRIAGE(routed.triage.map { meta, state -> [ meta, state ?: [] ] }, atlas, site_config, answer_cache)
    READ(TRIAGE.out.state.mix(routed.read), atlas, site_config, answer_cache)
    JUDGE_PAGE(READ.out.state, READ.out.judge_requests, READ.out.judge_rows, atlas, site_config, answer_cache, params.reviewer)

    FINISH(
        JUDGE_PAGE.out.state,
        ch_based.map { meta, base, _state -> [ meta, base.text ] },
        TRIAGE.out.answers.mix(READ.out.answers).mix(JUDGE_PAGE.out.answers),
        TRIAGE.out.local_usage,
        atlas
    )

    //
    // The run summary: every samplesheet gene is packaged, has nothing to read, or failed, and a failure names its process and whether it
    // was the gene's content (curator exit 1: the gene is dropped, the run goes on) or the infrastructure.
    // base.config's error strategy appends each failure to pipeline_info/failed_tasks.tsv as it happens.
    //
    // packaged (genes.tsv and the end-of-run warnings): the gene's PACKAGE has emitted, noted at that moment and not when a
    // channel completes, so a run that stops during REPORT, or in another gene's PACKAGE, still lists the packages written.
    // done (the exit status below): its REPORT has finished too, so a gene whose REPORT failed still fails the run.
    FINISH.out.bundle.subscribe { meta, _bundle -> packaged_done << meta.gene }
    def packaged_genes = FINISH.out.report.map { meta, _json, _md -> meta.gene }
    READ.out.nothing.map { meta, _files -> meta.gene }.collect().subscribe { done -> nothing_done = done }
    ch_checked.map { meta, _state -> meta.gene }.collect().subscribe { genes -> sheet_done = genes }
    //
    // The exit status: a run in which a samplesheet gene ends `failed` exits 1, naming each such gene (tests/pipeline.nf.test).
    // The message is made once every gene's path has ended: the collect emits when the mix of its three channels is complete.
    // RUN_STATUS runs only when the message names a gene, and exits 1 under its own errorStrategy 'finish', so what is still
    // being published completes first (see the module). onComplete still writes genes.tsv. A run that stops on its own error
    // first (an exit 2, say) runs no RUN_STATUS, and reports that error. `ch_checked` is never empty, so the mix always emits.
    def run_failed = ch_checked.map { meta, _state -> [ 'sheet', meta.gene ] }
        .mix(packaged_genes.map { gene -> [ 'done', gene ] }, READ.out.nothing.map { meta, _files -> [ 'done', meta.gene ] })
        .collect(flat: false)
        .flatMap { tagged ->
            def sheet = tagged.findAll { x -> x[0] == 'sheet' }.collect { x -> x[1] }
            def done = tagged.findAll { x -> x[0] == 'done' }.collect { x -> x[1] }
            def failures = file("${outdir}/pipeline_info/failed_tasks.tsv")
            def failed = genesSummary(sheet, done, failures.exists() ? failures.readLines() : []).findAll { x -> x[1] == 'failed' }
            failed ? [ "${failed.collect { x -> x[0] }.unique().size()} of ${sheet.size()} gene(s) failed: ".toString() + failed.collect { x -> "${x[0]} (${x[2]}, ${x[3]})" }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv" ] : []
        }
    RUN_STATUS(run_failed)
    workflow.onComplete {
        def failures = file("${outdir}/pipeline_info/failed_tasks.tsv")
        def rows = genesSummary(sheet_done ?: [], packaged_done as List, failures.exists() ? failures.readLines() : [], nothing_done ?: [])
        file("${outdir}/pipeline_info").mkdirs()
        file("${outdir}/pipeline_info/genes.tsv").text = rows.collect { x -> x.join('\t') }.join('\n') + '\n'
        def nothing = rows.findAll { x -> x[1] == 'nothing to read' }
        if (nothing) {
            log.info "genes with no paper to read (triage decisions published, no package): " + nothing.collect { x -> x[0] }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv"
        }
        def shared = sharedBaseWarning(packaged_done as List)
        if (shared) {
            log.warn shared
        }
        // a packaged gene's recorded failure: its shadowed screen failed, and the check decided every hit (see genesSummary)
        def screenless = rows.findAll { x -> x[1] == 'packaged' && x[2] == 'TRIAGE_SCREEN' }
        if (screenless) {
            log.warn "packaged without their screen's answers: " + screenless.collect { x -> "${x[0]} (${x[2]}, ${x[3]}, exit ${x[4]})" }.join(', ') + ": the check decided every hit, and qualify triage has no screen answers to score for them -- see ${outdir}/pipeline_info/genes.tsv"
        }
        // a package was written and a later task of the gene failed (its REPORT, in practice)
        def late = rows.findAll { x -> x[1] == 'packaged' && !(x[2] in ['-', 'TRIAGE_SCREEN']) }
        if (late) {
            log.warn "packaged, then a task failed: " + late.collect { x -> "${x[0]} (${x[2]}, ${x[3]}, exit ${x[4]})" }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv"
        }
        def failed = failedGenesWarning(rows, outdir)
        if (failed) {
            log.warn failed
        }
    }

    //
    // Collate and save software versions
    //
    def topic_versions = channel.topic("versions")
        .distinct()
        .branch { entry ->
            versions_file: entry instanceof Path
            versions_tuple: true
        }

    def topic_versions_string = topic_versions.versions_tuple
        .map { process, tool, version ->
            [ process[process.lastIndexOf(':')+1..-1], "  ${tool}: ${version}" ]
        }
        .groupTuple(by:0)
        .map { process, tool_versions ->
            tool_versions.unique().sort()
            "${process}:\n${tool_versions.join('\n')}"
        }

    softwareVersionsToYAML(ch_versions.mix(topic_versions.versions_file))
        .mix(topic_versions_string)
        .collectFile(
            storeDir: "${outdir}/pipeline_info",
            name:  'gene-literature-curation_software_'  + 'versions.yml',
            sort: true,
            newLine: true
        )
    emit:
    based          = ch_based.map { meta, base, _state -> [ meta, base ] }   // channel: [ meta (with base), base.json ]
    packaged       = FINISH.out.bundle          // channel: [ meta, package folder ]
    reports        = FINISH.out.report           // channel: [ meta, report.json, report.md ]
    versions       = ch_versions                 // channel: [ path(versions.yml) ]
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    THE END
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
