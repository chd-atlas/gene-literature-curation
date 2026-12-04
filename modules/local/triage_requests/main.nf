include { sq } from '../shell_quote'

process TRIAGE_REQUESTS {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(state)   // the state after SEARCH
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("triage-requests.jsonl"), emit: requests

    script:
    // Reads only: PubMed supplies each pending hit's record. Nothing is exported, so the file is the
    // only output and an empty file means no hit is pending.
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = state ? "--state '${state}'" : ''
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} --network ${cassette} \\
        -- chd-curator triage-requests '${meta.gene}' --root root --out triage-requests.jsonl
    """
}
