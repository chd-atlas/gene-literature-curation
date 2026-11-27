/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT MODULES / SUBWORKFLOWS / FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
include { softwareVersionsToYAML } from '../subworkflows/nf-core/utils_nfcore_pipeline'
include { PREFLIGHT              } from '../modules/local/preflight'
include { BASE                   } from '../modules/local/base'
include { checkRows; runId; atlasHead; sha256Hex } from '../subworkflows/local/utils_nfcore_literature-pipeline_pipeline'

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

    // The atlas is made absolute once and passed everywhere as a value, never staged.
    def atlas      = file(params.atlas, checkIfExists: true).toAbsolutePath().toString()
    def atlas_head = atlasHead(atlas)
    def run_id     = runId(params.run_id, workflow.sessionId)
    log.info "run id: ${run_id}"

    //
    // PREFLIGHT: the atlas resolves every gene, the site is checked; nothing else starts before it succeeds
    //
    PREFLIGHT(
        atlas,
        file(params.site_config, checkIfExists: true),
        ch_samplesheet.map { meta, _state -> meta.typed }.collect(),
        params.triage_shadow
    )

    // The checks that need preflight.json, then one BASE per gene
    def ch_checked = ch_samplesheet
        .collect(flat: false)
        .map { rows -> [ rows ] }
        .combine(PREFLIGHT.out.json)
        .flatMap { rows, preflight ->
            def checked = checkRows(rows, preflight, run_id)
            if (checked.error) {
                throw new nextflow.exception.AbortOperationException(checked.error)
            }
            checked.rows
        }

    BASE(ch_checked.map { meta, _state -> meta }, atlas, atlas_head ?: '')

    // meta.base is the sha256 of base.json's bytes; later processes take [ meta, state ]
    def ch_based = BASE.out.base.map { meta, base -> [ meta + [ base: sha256Hex(base) ], base ] }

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

    def ch_collated_versions = softwareVersionsToYAML(ch_versions.mix(topic_versions.versions_file))
        .mix(topic_versions_string)
        .collectFile(
            storeDir: "${outdir}/pipeline_info",
            name:  'literature-pipeline_software_'  + 'versions.yml',
            sort: true,
            newLine: true
        )
    emit:
    based          = ch_based                    // channel: [ meta (with base), base.json ]
    versions       = ch_versions                 // channel: [ path(versions.yml) ]
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    THE END
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
