process TEXTS {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after TRIAGE, or [] for a backfill (the atlas's own files)
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = state ? "--state '${state}'" : ''
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator texts '${meta.gene}' --run '${meta.run_id}' --root root
    """
}
