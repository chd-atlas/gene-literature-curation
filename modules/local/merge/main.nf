process MERGE {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(states, stageAs: 'in-?/*')   // BATCH's state and every reader's: scratch-root lays them over as one
    val atlas                                          // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // scratch-root refuses two states that hold one file with different bytes, so a state that disagrees
    // with another fails here and not silently. The merge reads PubMed for the papers the first reader cites.
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = (states instanceof List ? states : [states]).collect { "--state '${it}'" }.join(' ')
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator merge '${meta.gene}' --run '${meta.run_id}' --root root
    """
}
