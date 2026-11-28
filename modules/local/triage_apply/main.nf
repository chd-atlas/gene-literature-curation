process TRIAGE_APPLY {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in'), path(decisions)   // the state after SEARCH, and the combine's last decisions
    val atlas                                       // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // Exit 1 when a hit is still awaiting the check, or a screen-tier exclusion is in a risky class: that
    // fails this gene on content and stops nowhere else.
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator triage-apply '${meta.gene}' --decisions '${decisions}' --root root
    """
}
