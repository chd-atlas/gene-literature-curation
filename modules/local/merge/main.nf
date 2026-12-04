include { sq } from '../shell_quote'

process MERGE {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(states, stageAs: 'in-?/*')   // BATCH's state and every reader's: scratch-root lays them over as one
    val atlas                                          // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    // scratch-root refuses two states that hold one file with different bytes, so a state that disagrees
    // with another fails here and not silently. The merge reads PubMed for the papers the first reader cites.
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = (states instanceof List ? states : [states]).collect { x -> "--state '${x}'" }.join(' ')
    // The study type of each paper the readers left without one (curator's rules say "ask the curator" when no type fits
    // a design): `PMID:<n>=<StudyType>` entries joined by `;`, from the samplesheet's study_types column or --study_types.
    // merge refuses an entry for a paper that is not such a paper of this gene, and a type the atlas does not list.
    def types    = (meta.study_types ?: '').tokenize(';').collect { t -> " --study-type ${sq(t)}" }.join('')
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator merge '${meta.gene}' --run '${meta.run_id}'${types} --root root
    """
}
