include { sq } from '../shell_quote'

process BATCH {
    tag "${meta.gene}"
    label 'process_single'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after TEXTS (or the samplesheet's, at start_at batch)
    val atlas                      // the absolute atlas path, never staged

    output:
    // state and rows are optional only for the outcome below; the script fails a gene that has the state and no row
    tuple val(meta), path("state_out"), emit: state, optional: true
    // one request row per batch, each in its own file, so a reader's task depends on its batch alone
    tuple val(meta), path("row-*.jsonl", arity: '0..*'), emit: rows, optional: true
    // the outcome "nothing to read": the triaged state's files and a note, published for the owner; no state and no rows
    tuple val(meta), path("nothing_to_read/*"), emit: nothing, optional: true

    script:
    // The extract and the blind-read rows of a batch are identical, so one file serves both roles.
    // `--fields` serves a backfill, which only this module's tests reach: the samplesheet refuses `mode: backfill` and a `fields` column.
    def fields = meta.mode == 'backfill' ? " --fields '${meta.fields}'" : ''
    def budget = params.batch_budget_kb ? " --budget-kb ${params.batch_budget_kb as int}" : ''
    """
    # A run with no paper to read (every hit excluded, or every included paper already cited) is a result: curator's
    # batch says so with exit 2 and the line "error: <GENE>: no paper to read" on its stdout. Exactly that refusal
    # finishes the gene here; any other exit 2 still stops the run, and any other status is passed on unchanged.
    rc=0
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator batch '${meta.gene}' --run '${meta.run_id}' --mode '${meta.mode}'${fields}${budget} --root root \\
        :: chd-curator read-requests '${meta.gene}' --run '${meta.run_id}' --role extract --out requests.jsonl --root root \\
        > batch.out 2>&1 || rc=\$?
    cat batch.out
    if [ "\$rc" -eq 2 ] && grep -qxF 'error: ${meta.gene}: no paper to read' batch.out; then
        mkdir nothing_to_read
        if [ -e state_in ]; then cp -rL state_in/. nothing_to_read/; fi
        echo "${meta.gene}: run ${meta.run_id} has no paper to read: every triaged hit is excluded or already cited. The triage decisions are in curation/literature/${meta.gene}.yaml." > nothing_to_read/nothing-to-read.txt
        exit 0
    fi
    [ "\$rc" -eq 0 ] || exit "\$rc"
    # split is not run on an empty file: some implementations write one empty output file for empty input, which would
    # pass the output check and send an empty row to EXTRACT. A planned run always has a request row, so none is a failure.
    [ -s requests.jsonl ] || { echo "${meta.gene}: batch planned the run but wrote no request row" >&2; exit 1; }
    split -l 1 -d -a 3 --additional-suffix=.jsonl requests.jsonl row-
    """
}
