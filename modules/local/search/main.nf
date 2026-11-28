process SEARCH {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // [] for a gene that has never been searched: the atlas's own files; else a state to search again
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    // The first process of a gene starts from the atlas's own files, with no --state; a gene searched before
    // brings its state, and the search is recorded beside the earlier ones. The search writes the gene's
    // literature file inside a scratch root, never the atlas; export-state carries it out.
    def cassette = params.http_cassette ? "--cassette '${params.http_cassette}'" : ''
    def from     = state ? "--state '${state}'" : ''
    def run_on   = params.run_on ? " --run-on '${params.run_on}'" : ''
    """
    in-scratch-root --atlas '${atlas}' --gene '${meta.gene}' ${from} --run '${meta.run_id}' --dest state_out \\
        --network ${cassette} \\
        -- chd-curator search '${meta.gene}' --root root${run_on}
    """
}
