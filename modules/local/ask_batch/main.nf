include { sq } from '../shell_quote'

// One batch of requests put to a capable model. The one module of three roles, included under the name each runs as:
// EXTRACT (extract), BLIND_READ (blind-read) and JUDGE (judge). moduleName() in the utils subworkflow lists the three.
process ASK_BATCH {
    tag "${meta.gene}:${batch}"
    label 'process_single'
    label 'tier_capable'
    maxForks params.max_model_tasks

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), val(batch), path(state, stageAs: 'state_in'), path(requests)   // the state the step starts from, and one request row
    val role                                                   // extract, blind-read or judge
    val atlas                                                  // the absolute atlas path, never staged
    path site_config
    val answer_cache                                           // the absolute answer cache directory, never staged

    output:
    tuple val(meta), val(batch), path("state_out"), emit: state
    tuple val(meta), path("*.answers.jsonl"), emit: answers

    script:
    def prefix = task.ext.prefix ?: "${meta.gene}.${role}"
    // ask writes the batch's contract files under the run directory of a scratch root, never the atlas;
    // export-state then carries out only what the next step may start from, and refuses anything else
    // written under curation/ or local/. The answers file stays in the task directory, outside the root.
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    mkdir -p ${sq(answer_cache)}

    chd-curator scratch-root --atlas ${sq(atlas)} --dest root --gene '${meta.gene}' --state '${state}'
    chd-curator ask --role ${role} \\
        --requests '${requests}' --answers '${prefix}.answers.jsonl' \\
        --site ${sq(site_config)} --root root --cache ${sq(answer_cache)} \\
        --validate check-batch --run '${meta.run_id}'
    chd-curator export-state --root root --gene '${meta.gene}' --run '${meta.run_id}' --dest state_out
    """
}
