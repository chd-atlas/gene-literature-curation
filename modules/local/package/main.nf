process PACKAGE {
    tag "${meta.gene}"
    label 'process_single'

    container "${params.curator_container}"

    input:
    tuple val(meta), path(state, stageAs: 'state_in'), val(base_json), val(roles), path(answers, stageAs: 'answers/?/*')
    val atlas                                           // the absolute atlas path, never staged

    output:
    // one entry per file or folder of the package (proposal/, run/, texts/, review.html, package.json), so that
    // publishDir can drop the folder's own name (a folder output is published under that name, whole)
    tuple val(meta), path("package/*"), emit: bundle

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    // base_json is the text of BASE's base.json, so a resume with an unchanged base finds this task's inputs
    // unchanged (a staged copy would carry the path of BASE's new work folder). roles[i] names answers[i]:
    // the caller sorts both, so the order, and the cache key with it, does not depend on arrival.
    def files = answers instanceof List ? answers : [answers]
    def given = [ roles, files ].transpose().collect { role, file -> "--answers '${role}=${file}'" }.join(' ')
    """
    cat > base.json <<'BASE_JSON_END'
${base_json}
BASE_JSON_END
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' --state '${state}' \\
        -- chd-curator package --root root --gene '${meta.gene}' --run '${meta.run_id}' \\
           --base base.json --out package ${given}
    """
}
