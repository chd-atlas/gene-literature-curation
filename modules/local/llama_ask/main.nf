include { sq } from '../shell_quote'

process LLAMA_ASK {
    tag "${meta.gene}"
    label 'process_single'
    label 'local_model_big'
    maxForks params.max_model_tasks

    container "${params.curator_llama_container}"

    input:
    tuple val(meta), path(requests)   // one row per hit: {key, gene, inputs: {gene, hit}}
    val atlas                         // the absolute atlas path, never staged: the rules and schemas it reads
    path site_config
    val answer_cache                  // the absolute answer cache directory, never staged
    path model_file                   // the GGUF: params.local_model_file, staged as a link and never copied

    output:
    tuple val(meta), path("*.answers.jsonl"), emit: answers
    // {cpus, seconds, job_id}: the only source of the report's local core-hours
    tuple val(meta), path("*.answers.jsonl.local-usage.json"), emit: local_usage

    script:
    def prefix = task.ext.prefix ?: "${meta.gene}.triage-screen"
    // Only the screen is ever shadowed: curator exits 2 for --shadow on any other role.
    def shadow = meta.shadow in [true, 'true'] ? ' --shadow' : ''
    // The module stands in for TRIAGE_SCREEN when a site runs its screen on a local server, so it
    // has the same role, the same --allow-errors (an error row is a hit the combine step sends on)
    // and the same answers name. The server's flags are the site role's settings.server_args:
    // serve-and-ask.sh refuses a role without them and takes none from here, so the flags that run
    // are the flags the register qualified.
    def refusal = params.local_model_file ? '' : 'echo "LLAMA_ASK: params.local_model_file is not set (the GGUF the local server loads)" >&2; exit 2'
    """
    ${refusal}
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    ATLAS_CLI="\${CHD_ATLAS_CLI:-}"
    [ -n "\$ATLAS_CLI" ] || ATLAS_CLI=${sq(atlas + '/.venv/bin/chd-atlas')}
    mkdir -p ${sq(answer_cache)}

    RC=0
    bash "\$(chd-curator job-script serve-and-ask.sh)" \\
        --site ${sq(site_config)} --role triage-screen --model-file ${sq(model_file)} \\
        -- --requests '${requests}' --answers '${prefix}.answers.jsonl' \\
        --root ${sq(atlas)} --cache ${sq(answer_cache)} \\
        --atlas-cli "\$ATLAS_CLI" --allow-errors${shadow} || RC=\$?
    # serve-and-ask.sh: its exit is ask's, 2 for a bad argument, and 1 when the server exited before it was healthy or
    # was not healthy in time, or when no port was free. ask itself exits 1 on an OSError, and with --allow-errors 0 on
    # error rows, so a server that dies after it was healthy leaves error rows for the requests it did not answer, and 0
    # (measured with the stub server). None of these 1s is the gene's: 75 (infrastructure), where 1 would drop the gene
    # as content. 0, 2 and 75 pass through: curator's own 75 (an outage) stays 75. (curator v0.1.3, read: serve-and-ask.sh, and cli.py's ask_command.)
    if [ "\$RC" -eq 1 ]; then RC=75; fi
    exit "\$RC"
    """
}
