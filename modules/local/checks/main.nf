include { sq } from '../shell_quote'

process CHECKS {
    tag "${meta.gene}"
    label 'process_single'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in')   // the state after PLACE
    val atlas                                           // the absolute atlas path, never staged
    val reviewer                                        // the reviewer's name, shown on the page

    output:
    tuple val(meta), path("state_out"), emit: state

    script:
    // quotes writes quotes.json into the run (a quote not found is shown on the review page, not fatal).
    // check-validate fails the task (exit 1, content) for any validator error but the one review-page accepts, before the
    // page is written.
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        --run '${meta.run_id}' --dest state_out \\
        -- chd-curator quotes '${meta.gene}' --run '${meta.run_id}' --root root \\
        :: check-validate root \\
        :: chd-curator review-page '${meta.gene}' --run '${meta.run_id}' --reviewer ${sq(reviewer)} --root root
    """
}
