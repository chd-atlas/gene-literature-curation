process PLACE {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'
    maxForks 1      // VariantValidator answers one request a second

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after ASSEMBLE
    val atlas                                           // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator normalise '${meta.gene}' --run '${meta.run_id}' --root root
    """
}
