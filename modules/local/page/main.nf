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
    """
    in-scratch-root --atlas '${atlas}' --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator review-page '${meta.gene}' --run '${meta.run_id}' --reviewer '${reviewer}' --root root
    """
}
