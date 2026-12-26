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
    // An error row is a hit the combine step sends on, so ask exits 0 over one. A model that is down would make a row of every
    // hit that way, each after curator's 85 s of backoff, so the last hit is asked alone first (the last, because an interrupted
    // run has cached the earlier ones). No answer there fails the step as CLUSTER_ASK's outage does: exit 75, which
    // conf/base.config ignores and the run's summary names. A cached answer needs no model.
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    mkdir -p ${sq(answer_cache)}

    ask() {
        chd-curator ask --role triage-screen --requests "\$1" --answers "\$2" \\
            --site ${sq(site_config)} --root ${sq(atlas)} --cache ${sq(answer_cache)}${shadow} "\${@:3}"
    }
    first_error() { grep -m 1 -o '"error": "[^"]*"' "\$1" >&2 || true; }

    tail -n 1 '${requests}' > last.jsonl
    sed '\$d' '${requests}' > rest.jsonl
    : > rest.out
    rc=0
    ask last.jsonl last.out || rc=\$?
    if [ "\$rc" -eq 75 ]; then
        echo "the triage-screen model did not answer: is the server at the role's settings.base_url up, with its model loaded?" >&2
        first_error last.out
    fi
    [ "\$rc" -le 1 ] || exit "\$rc"
    [ ! -s rest.jsonl ] || ask rest.jsonl rest.out --allow-errors
    cat rest.out last.out > '${prefix}.answers.jsonl'

    # In shadow the answers are only the record, and none at all is a wrong address or model, not a hard hit
    if [ -n '${shadow}' ] && ! grep -q '"parsed": ' '${prefix}.answers.jsonl'; then
        echo "the triage-screen model answered none of \$(wc -l < '${requests}') hits: is settings.base_url the server's full address, with its /v1?" >&2
        first_error '${prefix}.answers.jsonl'
        exit 75
    fi
    """
}
