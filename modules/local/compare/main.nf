process COMPARE {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after MERGE
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state
    tuple val(meta), path("judge-requests.jsonl"), emit: judge_requests   // one row per judge manifest; empty when none
    tuple val(meta), path("judge-rows"), emit: judge_rows                 // a folder holding each row as a file of its own; empty when none

    script:
    """
    in-scratch-root --atlas '${atlas}' --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator compare '${meta.gene}' --run '${meta.run_id}' --root root \\
        :: chd-curator read-requests '${meta.gene}' --run '${meta.run_id}' --role judge --out judge-requests.jsonl --root root
    mkdir judge-rows
    split -l 1 -a 3 -d --additional-suffix=.jsonl judge-requests.jsonl judge-rows/row-
    """
}
