process BATCH {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after TEXTS (or the samplesheet's, at start_at batch)
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state
    // one request row per batch, each in its own file, so a reader's task depends on its batch alone
    tuple val(meta), path("row-*.jsonl", arity: '1..*'), emit: rows

    script:
    // The extract and the blind-read rows of a batch are identical, so one file serves both roles.
    def fields = meta.mode == 'backfill' ? " --fields '${meta.fields}'" : ''
    def budget = params.batch_budget_kb ? " --budget-kb ${params.batch_budget_kb as int}" : ''
    """
    in-scratch-root --atlas '${atlas}' --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator batch '${meta.gene}' --run '${meta.run_id}' --mode '${meta.mode}'${fields}${budget} --root root \\
        :: chd-curator read-requests '${meta.gene}' --run '${meta.run_id}' --role extract --out requests.jsonl --root root \\
        :: split -l 1 -d -a 3 --additional-suffix=.jsonl requests.jsonl row-
    """
}
