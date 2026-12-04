include { sq } from '../shell_quote'

process COMPARE {
    tag "${meta.gene}"
    label 'process_single'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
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
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator compare '${meta.gene}' --run '${meta.run_id}' --root root \\
        :: chd-curator read-requests '${meta.gene}' --run '${meta.run_id}' --role judge --out judge-requests.jsonl --root root
    mkdir judge-rows
    # split is not run on an empty file. GNU coreutils split 8.32 writes no output file for an empty input (measured here
    # with the same options), so this guard changes nothing under it; it is kept for a split that writes one empty file for
    # empty input (not measured: no such split is available here), because an empty row file reaches JUDGE_PAGE's JSON parse
    # as "Text must not be null or empty" for a gene with nothing to judge
    if [ -s judge-requests.jsonl ]; then
        split -l 1 -a 3 -d --additional-suffix=.jsonl judge-requests.jsonl judge-rows/row-
    fi
    """
}
