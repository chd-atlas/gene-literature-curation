//
// Subworkflow with functionality specific to the chd-atlas/literature-pipeline pipeline
//

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { UTILS_NFSCHEMA_PLUGIN     } from '../../nf-core/utils_nfschema_plugin'
include { samplesheetToList         } from 'plugin/nf-schema'
include { paramsHelp                } from 'plugin/nf-schema'
include { completionSummary         } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NFCORE_PIPELINE     } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NEXTFLOW_PIPELINE   } from '../../nf-core/utils_nextflow_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW TO INITIALISE PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_INITIALISATION {

    take:
    version           // boolean: Display version and exit
    validate_params   // boolean: Boolean whether to validate parameters against the schema at runtime
    monochrome_logs   // boolean: Do not use coloured log outputs
    nextflow_cli_args //   array: List of positional nextflow CLI args
    outdir            //  string: The output directory where the results will be saved
    input             //  string: Path to input samplesheet
    help              // boolean: Display help message and exit
    help_full         // boolean: Show the full help message
    show_hidden       // boolean: Show hidden parameters in the help message

    main:

    ch_versions = channel.empty()

    //
    // Print version and exit if required and dump pipeline parameters to JSON file
    //
    UTILS_NEXTFLOW_PIPELINE (
        version,
        true,
        outdir,
        workflow.profile.tokenize(',').intersect(['conda', 'mamba']).size() >= 1
    )

    //
    // Validate parameters and generate parameter summary to stdout
    //

    def before_text = ""
    def after_text = ""
    if (monochrome_logs) {
        before_text = before_text.replaceAll(/\033\[[0-9;]*m/, '')
    }

    command = "nextflow run ${workflow.manifest.name} -profile <docker/singularity/.../institute> --input samplesheet.csv --outdir <OUTDIR>"

    UTILS_NFSCHEMA_PLUGIN (
        workflow,
        validate_params,
        null,
        help,
        help_full,
        show_hidden,
        before_text,
        after_text,
        command,
        null
    )

    //
    // Check config provided to the pipeline
    //
    UTILS_NFCORE_PIPELINE (
        nextflow_cli_args
    )

    //
    // Create channel from input file provided through params.input
    //

    // One row per gene: [ meta(gene, mode, fields, start_at), state folder or null ].
    // Every rule the schema can express is refused here, before any process runs.
    ch_samplesheet = channel
        .fromList(samplesheetToList(input, "${projectDir}/assets/schema_input.json"))
        .map { row ->
            def meta  = row[0]
            def state = row.size() > 1 && row[1] ? row[1] : null
            [ [ gene: meta.gene, typed: meta.gene, mode: meta.mode ?: 'new', fields: meta.fields ?: null,
                start_at: meta.start_at ?: 'search' ], state ]
        }

    emit:
    samplesheet = ch_samplesheet
    versions    = ch_versions
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW FOR PIPELINE COMPLETION
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_COMPLETION {

    take:
    monochrome_logs // boolean: Disable ANSI colour codes in log output

    main:

    //
    // Completion email and summary
    //
    workflow.onComplete {

        completionSummary(monochrome_logs)

    }

    workflow.onError {
        log.error "Pipeline failed. Please refer to troubleshooting docs for common issues: https://nf-co.re/docs/running/troubleshooting"
    }
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

//
// The checks that need the atlas's own answer about each gene (PREFLIGHT's preflight.json).
// Takes every samplesheet row in order. Returns [ error: <message> ] for the first refusal,
// naming the 1-based row and the column, or [ rows: [ [ meta, state ], ... ] ] with `gene` set
// to the approved symbol and `shadow` and `run_id` added. The caller throws the message: an
// exception thrown inside an imported function reaches the user as an InvocationTargetException
// with the message hidden in the log.
//
def checkRows(rows, preflight, run_id) {
    def genes = new groovy.json.JsonSlurper().parseText(preflight.text)
    def seen  = [:]
    def out   = []
    for (int i = 0; i < rows.size(); i++) {
        def n        = i + 1
        def meta     = rows[i][0]
        def state    = rows[i][1]
        def approved = genes.genes[meta.typed]
        if (!approved) {
            return [ error: "row ${n}, column 'gene': '${meta.typed}' was not resolved by the atlas" ]
        }
        if (seen.containsKey(approved)) {
            return [ error: "row ${n}, column 'gene': '${meta.typed}' is ${approved}, which row ${seen[approved]} already names" ]
        }
        seen[approved] = n
        if (state) {
            def problem = checkStateFolder(n, approved, file(state))
            if (problem) {
                return [ error: problem ]
            }
        }
        out << [ meta + [ gene: approved, shadow: genes.shadow, run_id: run_id ], state ]
    }
    return [ rows: out ]
}

//
// A state folder `chd-curator export-state` wrote must be for this gene: its literature file
// and its one run folder name the approved symbol. Returns the refusal, or null.
//
def checkStateFolder(n, approved, state) {
    def lit   = state.resolve('curation/literature')
    def runs  = state.resolve('local/literature/runs')
    def named = []
    if (lit.isDirectory()) {
        for (f in lit.listFiles()) {
            if (f.name.endsWith('.yaml')) {
                named << [ f.name - '.yaml', 'literature file' ]
            }
        }
    }
    if (!runs.isDirectory()) {
        return "row ${n}, column 'state': ${state} has no local/literature/runs folder (start_at batch needs the run)"
    }
    def dirs = runs.listFiles().findAll { it.isDirectory() }
    if (dirs.size() != 1) {
        return "row ${n}, column 'state': ${state} must hold exactly one run folder under local/literature/runs, found ${dirs.size()}"
    }
    named << [ dirs[0].name, 'run folder' ]
    for (pair in named) {
        if (pair[0] != approved) {
            return "row ${n}, column 'state': the ${pair[1]} in ${state} is for ${pair[0]}, but gene ${approved} was asked for"
        }
    }
    return null
}

//
// The run id: params.run_id, else nf- plus 12 hex digits of the session id, which -resume keeps.
//
def runId(run_id, session_id) {
    return run_id ?: 'nf-' + session_id.toString().replace('-', '').take(12)
}

//
// The atlas HEAD on the launch host, or null with a warning (BASE fills a commit the curator image cannot read).
//
def atlasHead(atlas) {
    try {
        def proc = [ 'git', '-C', atlas, 'rev-parse', 'HEAD' ].execute()
        def text = proc.text.trim()
        if (proc.waitFor() == 0 && text ==~ /[0-9a-f]{40}/) {
            return text
        }
    } catch (Exception e) {
        // fall through to the warning
    }
    log.warn "could not read the atlas HEAD with git in ${atlas}; base.json will carry a null commit when the curator image has no git"
    return null
}

//
// sha256 (hex) of a file's bytes.
//
def sha256Hex(path) {
    def md = java.security.MessageDigest.getInstance('SHA-256')
    return md.digest(path.bytes).collect { String.format('%02x', it & 0xff) }.join('')
}
