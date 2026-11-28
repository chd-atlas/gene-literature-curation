process ASSEMBLE {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(states, stageAs: 'in-?/*')   // COMPARE's state and every judge's: scratch-root lays them over as one
    val atlas                                          // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // scratch-root refuses two states that hold one file with different bytes, so a judge's state that
    // disagrees with COMPARE's fails here and not silently. assemble applies the judges' findings, the
    // notation rules and the blind agreement to the gene's literature file.
    def from = (states instanceof List ? states : [states]).collect { "--state '${it}'" }.join(' ')
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator assemble '${meta.gene}' --run '${meta.run_id}' --root root
    """
}
