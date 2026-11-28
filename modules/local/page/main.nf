process PAGE {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after CHECKS
    val atlas                                           // the absolute atlas path, never staged
    val reviewer                                        // the reviewer's name, shown on the page

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator review-page '${meta.gene}' --run '${meta.run_id}' --reviewer ${sq(reviewer)} --root root
    """
}
