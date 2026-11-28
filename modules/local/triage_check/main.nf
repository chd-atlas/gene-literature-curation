process TRIAGE_CHECK {
    tag "${meta.gene}"
    label 'process_single'
    label 'tier_capable'
    maxForks params.max_model_tasks

    container "${params.curator_container}"

    input:
    tuple val(meta), path(requests)   // one row per hit: {key, gene, inputs: {gene, hit}}
    val atlas                         // the absolute atlas path, never staged: the rules and schemas it reads
    path site_config
    val answer_cache                  // the absolute answer cache directory, never staged

    output:
    tuple val(meta), path("*.answers.jsonl"), emit: answers

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    def prefix = task.ext.prefix ?: "${meta.gene}.triage-check"
    // An error row is a hit the combine step sends on, so ask exits 0 over one.
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    ATLAS_CLI="\${CHD_ATLAS_CLI:-}"
    [ -n "\$ATLAS_CLI" ] || ATLAS_CLI=${sq(atlas + '/.venv/bin/chd-atlas')}
    mkdir -p ${sq(answer_cache)}

    chd-curator ask --role triage-check \\
        --requests '${requests}' --answers '${prefix}.answers.jsonl' \\
        --site ${sq(site_config)} --root ${sq(atlas)} --cache ${sq(answer_cache)} \\
        --atlas-cli "\$ATLAS_CLI" --allow-errors
    """
}
