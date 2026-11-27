/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT MODULES / SUBWORKFLOWS / FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
include { softwareVersionsToYAML } from '../subworkflows/nf-core/utils_nfcore_pipeline'
include { PREFLIGHT              } from '../modules/local/preflight'
include { BASE                   } from '../modules/local/base'
include { TRIAGE_SCREEN          } from '../modules/local/triage_screen'
include { TRIAGE_CHECK           } from '../modules/local/triage_check'
include { EXTRACT                } from '../modules/local/extract'
include { BLIND_READ             } from '../modules/local/blind_read'
include { JUDGE                  } from '../modules/local/judge'
include { checkRows; checkSite; roleProcesses; secretDefined; runId; atlasHead; sha256Hex } from '../subworkflows/local/utils_nfcore_literature-pipeline_pipeline'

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

    // The labels each model process declares (module.nf), which decide where a role's process may run
    def meta_of_modules = nextflow.script.ScriptMeta.get(this)
    def modelLabels = roleProcesses().values().collectEntries { name ->
        [ name, meta_of_modules.getProcess(name).getProcessConfig().getLabels() ]
    }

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
            // after the rows: a claude_code role placed under a non-local executor or a container, or a
            // key that is not a defined secret, stops the run before any gene process (BASE) starts
            def refusal = checkSite(preflight, modelLabels, session.config, 'CHDATLAS_LITERATURE_PIPELINE:LITERATURE_PIPELINE', { name -> secretDefined(name) }, System.getenv('NXF_EXECUTOR'))
            if (refusal) {
                throw new nextflow.exception.AbortOperationException(refusal)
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
