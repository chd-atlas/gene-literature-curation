include { sq } from '../shell_quote'

process PLACE {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'
    maxForks 1      // VariantValidator answers one request a second

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after ASSEMBLE
    val atlas                                           // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator normalise '${meta.gene}' --run '${meta.run_id}' --root root
    """
}
