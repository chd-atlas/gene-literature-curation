process CHECKS {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after PLACE
    val atlas                                           // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // quotes writes quotes.json into the run (a quote not found is shown on the review page, not fatal).
    // check-validate fails the task (exit 1, content) for any validator error but the one review-page accepts.
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator quotes '${meta.gene}' --run '${meta.run_id}' --root root \\
        :: check-validate root
    """
}
