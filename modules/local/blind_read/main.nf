process BLIND_READ {
    tag "${meta.gene}:${batch}"
    label 'process_single'
    label 'tier_capable'
    maxForks params.max_model_tasks

    container "${params.curator_container}"

    input:
    tuple val(meta), val(batch), path(state, stageAs: 'state_in'), path(requests)   // the state the step starts from, and one request row
    val atlas                                                  // the absolute atlas path, never staged
    path site_config
    val answer_cache                                           // the absolute answer cache directory, never staged

    output:
    tuple val(meta), val(batch), path("state_out"), emit: state
    tuple val(meta), path("*.answers.jsonl"), emit: answers

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    def prefix = task.ext.prefix ?: "${meta.gene}.blind-read"
    // ask writes the batch's contract files under the run directory of a scratch root, never the atlas;
    // export-state then carries out only what the next step may start from, and refuses anything else
    // written under curation/ or local/. The answers file stays in the task directory, outside the root.
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    ATLAS_CLI="\${CHD_ATLAS_CLI:-}"
    [ -n "\$ATLAS_CLI" ] || ATLAS_CLI=${sq(atlas + '/.venv/bin/chd-atlas')}
    mkdir -p ${sq(answer_cache)}

    chd-curator scratch-root --atlas ${sq(atlas)} --dest root --gene '${meta.gene}' --state '${state}'
    chd-curator ask --role blind-read \\
        --requests '${requests}' --answers '${prefix}.answers.jsonl' \\
        --site ${sq(site_config)} --root root --cache ${sq(answer_cache)} \\
        --atlas-cli "\$ATLAS_CLI" --validate check-batch --run '${meta.run_id}'
    chd-curator export-state --root root --gene '${meta.gene}' --run '${meta.run_id}' --dest state_out
    """
}
