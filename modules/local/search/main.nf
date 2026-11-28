process SEARCH {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // [] : the atlas's own files (the sheet gives a state only with start_at batch, which does not search)
    val atlas                      // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // SEARCH starts from the atlas's own files, with no --state (the samplesheet refuses a state with
    // start_at search); with a state, the search would be recorded beside the earlier ones. The search writes the gene's
    // literature file inside a scratch root, never the atlas; export-state carries it out.
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = state ? "--state '${state}'" : ''
    def run_on   = params.run_on ? " --run-on ${sq(params.run_on)}" : ''
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} --run '${meta.run_id}' --dest state_out \\
        --network ${cassette} \\
        -- chd-curator search '${meta.gene}' --root root${run_on}
    """
}
