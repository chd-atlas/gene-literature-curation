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
include { EXTRACT                } from '../modules/local/extract'
include { BLIND_READ             } from '../modules/local/blind_read'
include { JUDGE                  } from '../modules/local/judge'
include { checkRows; checkSite; roleProcesses; simpleName; secretDefined; runId; atlasHead; sha256Hex; genesSummary; sharedBaseWarning; checkOutdir; outsideAtlas; checkCuratorVersion } from '../subworkflows/local/utils_nfcore_literature-pipeline_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    RUN MAIN WORKFLOW
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow LITERATURE_PIPELINE {

    take:
    ch_samplesheet // channel: [ meta, state ], one per gene
    outdir

    main:

    def ch_versions = channel.empty()
    def sheet_done = null       // set once by a subscribe below, read by onComplete
    def packaged_done = null
    def nothing_done = null     // genes with no paper to read
    // (an earlier run's genes.tsv and failed_tasks.tsv are deleted in main.nf, before the schemas are checked)

    // The atlas is made absolute once, with symbolic links resolved (the path a container binds), and passed
    // everywhere as a value, never staged.
    def atlas      = file(params.atlas, checkIfExists: true).toRealPath().toString()
    def atlas_head = atlasHead(atlas)
    // The pipeline never writes the atlas: refused before anything is created, the answer cache included
    def named = [ '--outdir': outdir, '-work-dir': workflow.workDir ]
    if (params.answer_cache) {
        named['--answer_cache'] = params.answer_cache
    }
    def inside = outsideAtlas(atlas, named)
    if (inside) {
        throw new nextflow.exception.AbortOperationException(inside)
    }
    // The earlier attempt's curator, read before PREFLIGHT can publish anything (null when it left none)
    def version_file = file("${outdir}/pipeline_info/curator_version.txt")
    def earlier_curator = version_file.exists() ? version_file.text : null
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

    // The labels each model process declares (module.nf), which decide where a role's process may run
    def all_processes = nextflow.script.ScriptMeta.allProcesses()
    def modelLabels = roleProcesses().values().flatten().collect { x -> simpleName(x) }.unique().collectEntries { name ->
        [ name, all_processes.find { p -> p.name == name }.getProcessConfig().getLabels() ]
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
            def refusal = checkSite(preflight, modelLabels, nextflow.Global.session.config, 'CHDATLAS_LITERATURE_PIPELINE:LITERATURE_PIPELINE', { name -> secretDefined(name) }, System.getenv('NXF_EXECUTOR'))
            if (refusal) {
                throw new nextflow.exception.AbortOperationException(refusal)
            }
            // a -resume reuses tasks an earlier curator ran: refused when this one differs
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
    // The route of each gene: a new search starts at TRIAGE; start_at batch starts at READ. (The sheet refuses
    // mode backfill, so READ's backfill branch is reached only from its own module tests.)
    //
    def routed = ch_based.map { meta, _base, state -> [ meta, state ] }.branch { meta, _state ->
        triage: meta.mode == 'new' && meta.start_at == 'search'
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
    // packaged: the package is written and its report is too
    def packaged_genes = FINISH.out.report.map { meta, _json, _md -> meta.gene }
    packaged_genes.collect().subscribe { done -> packaged_done = done }
    READ.out.nothing.map { meta, _files -> meta.gene }.collect().subscribe { done -> nothing_done = done }
    ch_checked.map { meta, _state -> meta.gene }.collect().subscribe { genes -> sheet_done = genes }
    //
    // The exit status: a run in which a samplesheet gene ends `failed` exits non-zero (1), naming each one. This runs once every
    // gene's path has ended (the three channels above are complete), so every file a packaged gene publishes is already written.
    // The throw sets the status; onComplete still writes genes.tsv. Not reached by a run that stopped on its own error (exit 2, a
    // failed retry): that run's error is the one reported. `ch_checked` is never empty, so the mix always emits.
    ch_checked.map { meta, _state -> [ 'sheet', meta.gene ] }
        .mix(packaged_genes.map { gene -> [ 'done', gene ] }, READ.out.nothing.map { meta, _files -> [ 'done', meta.gene ] })
        .collect(flat: false)
        .subscribe { tagged ->
            def sheet = tagged.findAll { x -> x[0] == 'sheet' }.collect { x -> x[1] }
            def done = tagged.findAll { x -> x[0] == 'done' }.collect { x -> x[1] }
            def failures = file("${outdir}/pipeline_info/failed_tasks.tsv")
            def failed = genesSummary(sheet, done, failures.exists() ? failures.readLines() : []).findAll { x -> x[1] == 'failed' }
            if (failed) {
                throw new nextflow.exception.AbortOperationException("${failed.collect { x -> x[0] }.unique().size()} of ${sheet.size()} gene(s) not packaged: " + failed.collect { x -> "${x[0]} (${x[2]}, ${x[3]})" }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv")
            }
        }
    workflow.onComplete {
        def failures = file("${outdir}/pipeline_info/failed_tasks.tsv")
        def rows = genesSummary(sheet_done ?: [], packaged_done ?: [], failures.exists() ? failures.readLines() : [], nothing_done ?: [])
        file("${outdir}/pipeline_info").mkdirs()
        file("${outdir}/pipeline_info/genes.tsv").text = rows.collect { x -> x.join('\t') }.join('\n') + '\n'
        def nothing = rows.findAll { x -> x[1] == 'nothing to read' }
        if (nothing) {
            log.info "genes with no paper to read (triage decisions published, no package): " + nothing.collect { x -> x[0] }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv"
        }
        def shared = sharedBaseWarning(packaged_done ?: [])
        if (shared) {
            log.warn shared
        }
        // a packaged gene's recorded failure: its shadowed screen failed, and the check decided every hit (see genesSummary)
        def screenless = rows.findAll { x -> x[1] == 'packaged' && x[2] != '-' }
        if (screenless) {
            log.warn "packaged without their screen's answers: " + screenless.collect { x -> "${x[0]} (${x[2]}, ${x[3]}, exit ${x[4]})" }.join(', ') + ": the check decided every hit, and qualify triage has no screen answers to score for them -- see ${outdir}/pipeline_info/genes.tsv"
        }
        def failed = rows.findAll { x -> x[1] == 'failed' }
        if (failed) {
            log.warn "genes not packaged: " + failed.collect { x -> "${x[0]} (${x[2]}, ${x[3]})" }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv"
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
            name:  'literature-pipeline_software_'  + 'versions.yml',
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
