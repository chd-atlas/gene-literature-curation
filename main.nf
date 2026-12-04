#!/usr/bin/env nextflow
/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    chd-atlas/gene-literature-curation
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    Github : https://github.com/chd-atlas/gene-literature-curation
----------------------------------------------------------------------------------------
*/

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS / WORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { GENE_LITERATURE_CURATION  } from './workflows/gene-literature-curation'
include { PIPELINE_INITIALISATION } from './subworkflows/local/utils_nfcore_gene-literature-curation_pipeline'
include { PIPELINE_COMPLETION     } from './subworkflows/local/utils_nfcore_gene-literature-curation_pipeline'
include { outsideAtlas            } from './subworkflows/local/utils_nfcore_gene-literature-curation_pipeline'
/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    NAMED WORKFLOWS FOR PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

//
// WORKFLOW: Run main analysis pipeline depending on type of input
//
workflow CHDATLAS_GENE_LITERATURE_CURATION {

    take:
    samplesheet // channel: samplesheet read in from --input

    main:

    //
    // WORKFLOW: Run pipeline
    //
    GENE_LITERATURE_CURATION (
        samplesheet,
        params.outdir,
    )
}
/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    RUN MAIN WORKFLOW
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow {

    main:
    // Before anything is written or deleted below, in the initialisation or in the workflow: the pipeline never writes
    // the atlas, so an --outdir, --answer_cache or -work-dir inside it, or a launch folder inside it, is refused here.
    // The launch folder is named first: the default -work-dir lies beneath it, and launching elsewhere moves both. Not for
    // --help or --help_full (no pipeline runs; --show_hidden only widens a help request and runs the pipeline when given alone),
    // and not when --atlas or --outdir is missing or the atlas does not exist: the schema and the workflow's own
    // `file(params.atlas, checkIfExists: true)` refuse those later.
    if (params.atlas && params.outdir && !params.help && !params.help_full && file(params.atlas).exists()) {
        def named = [ 'the launch folder': workflow.launchDir, '--outdir': params.outdir, '-work-dir': workflow.workDir ]
        if (params.answer_cache) {
            named['--answer_cache'] = params.answer_cache
        }
        def inside = outsideAtlas(file(params.atlas).toRealPath().toString(), named)
        if (inside) {
            throw new nextflow.exception.AbortOperationException(inside)
        }
    }

    // Then the first thing a run does: delete the two files an earlier run in the same --outdir left in pipeline_info, so
    // a run that a schema refuses (before any workflow code below runs) does not read as that earlier run's outcome.
    // The error strategy appends to failed_tasks.tsv as the run goes, and the end of the run writes genes.tsv.
    // (not for --help or --help_full: they run no pipeline)
    if (params.outdir && !params.help && !params.help_full) {
        file("${params.outdir}/pipeline_info/genes.tsv").delete()
        file("${params.outdir}/pipeline_info/failed_tasks.tsv").delete()
    }

    //
    // SUBWORKFLOW: Run initialisation tasks
    //
    PIPELINE_INITIALISATION (
        params.version,
        params.validate_params,
        params.monochrome_logs,
        args,
        params.outdir,
        params.input,
        params.gene,
        params.site_config,
        params.help,
        params.help_full,
        params.show_hidden
    )

    //
    // WORKFLOW: Run main workflow
    //
    CHDATLAS_GENE_LITERATURE_CURATION (
        PIPELINE_INITIALISATION.out.samplesheet
    )
    //
    // SUBWORKFLOW: Run completion tasks
    //
    PIPELINE_COMPLETION (
        params.monochrome_logs,
    )
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    THE END
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
