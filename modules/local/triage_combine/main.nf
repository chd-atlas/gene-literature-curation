process TRIAGE_COMBINE {
    tag "${meta.gene}"
    label 'process_single'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(requests), path(screen), path(checks, stageAs: 'check-?/*')   // screen and checks may be empty
    // no atlas and no root: the command reads only these files

    output:
    tuple val(meta), path("decisions.json"), emit: decisions
    tuple val(meta), path("check-requests.jsonl"), emit: check_requests   // the check's owed requests; empty when none

    script:
    // Shadow is the screen's alone and the combine's: the check decides every hit it answered.
    def shadow = meta.shadow in [true, 'true'] ? ' --shadow' : ''
    // one staged file arrives as a Path, which iterates its name parts: make it a list first
    def checked = (checks instanceof List ? checks : [checks]).findAll { x -> x }.collect { x -> " --check '${x}'" }.join('')
    // A gene with no pending hit never ran the screen: its screen file is an empty one, so the combine
    // still writes the decisions file (with the gene) that apply reads as a no-op.
    def screen_file = screen ? "'${screen}'" : 'no-screen.jsonl'
    def make_empty = screen ? '' : ': > no-screen.jsonl'
    """
    ${make_empty}
    chd-curator triage-combine --requests '${requests}' --screen ${screen_file}${checked} \\
        --run '${meta.run_id}' --gene '${meta.gene}'${shadow} \\
        --out decisions.json --out-requests check-requests.jsonl
    """
}
