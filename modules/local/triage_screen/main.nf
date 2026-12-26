include { sq } from '../shell_quote'

process TRIAGE_SCREEN {
    tag "${meta.gene}"
    label 'process_single'
    label 'tier_local'
    maxForks params.max_model_tasks

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(requests)   // one row per hit: {key, gene, inputs: {gene, hit}}
    val atlas                         // the absolute atlas path, never staged: the rules and schemas it reads
    path site_config
    val answer_cache                  // the absolute answer cache directory, never staged

    output:
    tuple val(meta), path("*.answers.jsonl"), emit: answers

    script:
    def prefix = task.ext.prefix ?: "${meta.gene}.triage-screen"
    // Only the screen is ever shadowed: curator exits 2 for --shadow on any other role.
    def shadow = meta.shadow in [true, 'true'] ? ' --shadow' : ''
    // An error row is a hit the combine step sends on, so ask exits 0 over one. A model that is down makes a row of every hit
    // that way, each after curator's 85 s of backoff. So the first four hits are asked first (four: what the register's local
    // models take at a time), and in shadow, where the screen's answers are only the record, the step gives up when the model
    // replied to none of them: exit 75, as CLUSTER_ASK's outage is, which conf/base.config ignores and the run's summary names.
    // Out of shadow that would drop the gene, so every hit is asked. A cached answer is no error row.
    // Before the first request of each call curator reads the /props of a llama.cpp server and refuses (exit 2) one that is not its
    // entry's. In shadow that is a screen without a model again, so 75 and not a stopped run. Any other exit 2 is a mistake in the
    // site file that no server puts right, and stops the run: a key that is unset or that the server refuses (401, 403), or a role
    // that does not record what its server must be ("the role's settings.…").
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    mkdir -p ${sq(answer_cache)}

    ask() {
        status=0
        chd-curator ask --role triage-screen --requests "\$1.jsonl" --answers "\$1.out" \\
            --site ${sq(site_config)} --root ${sq(atlas)} --cache ${sq(answer_cache)} \\
            --allow-errors${shadow} > "\$1.log" 2>&1 || status=\$?
        cat "\$1.log"
        if [ "\$status" = 2 ] && [ -n '${shadow}' ] && grep -qiE "https?://[^ ]*/props[: ]|the server's /props" "\$1.log" \\
            && ! grep -qE "/props: HTTP 40[13]:|the role's settings\\." "\$1.log"; then
            echo "curator will not ask the server at the triage-screen role's settings.base_url, so the screen gives no answers. The address must end in /v1, and the server must be the llama-server the role's entry names, started with the entry's --alias, -c and -np (docs/usage.md, Local models)" >&2
            status=75
        fi
        [ "\$status" = 0 ] || exit "\$status"
    }

    head -n 4 '${requests}' > first.jsonl
    tail -n +5 '${requests}' > rest.jsonl
    ask first
    if [ -s rest.jsonl ]; then
        # `attempts` counts the model's replies, a refused one included: with none in any row, and no cached answer, nothing replied
        if [ -n '${shadow}' ] && ! grep -qv '"error": ' first.out && ! grep -q '"attempts": [1-9]' first.out; then
            grep -m 1 -o '"error": "[^"]*"' first.out >&2 || true
            echo "the triage-screen model replied to none of the first 4 hits, so the rest were not asked. If it is a server: is it up, and is settings.base_url its full address, /v1 included?" >&2
            exit 75
        fi
        ask rest
        cat rest.out >> first.out
    fi
    mv first.out '${prefix}.answers.jsonl'
    """
}
