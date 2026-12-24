include { sq } from '../shell_quote'

process MERGE {
    tag "${meta.gene}"
    label 'process_single'
    label 'network'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(states, stageAs: 'in-?/*')   // BATCH's state and every reader's: scratch-root lays them over as one
    val atlas                                          // the absolute atlas path, never staged

    output:
    tuple val(meta), path("state_out"), emit: state
    tuple val(meta), path("judge-requests.jsonl"), emit: judge_requests   // one row per judge manifest; empty when none
    tuple val(meta), path("judge-rows"), emit: judge_rows                 // a folder holding each row as a file of its own; empty when none

    script:
    // scratch-root refuses two states that hold one file with different bytes, so a state that disagrees
    // with another fails here and not silently. The merge reads PubMed for the papers the first reader cites.
    def cassette = params.http_cassette ? "--cassette ${sq(params.http_cassette)}" : ''
    def from     = (states instanceof List ? states : [states]).collect { x -> "--state '${x}'" }.join(' ')
    // The study type of each paper the readers left without one (curator's rules say "ask the curator" when no type fits
    // a design): `PMID:<n>=<StudyType>` entries joined by `;`, from the samplesheet's study_types column or --study_types.
    // merge refuses an entry for a paper that is not such a paper of this gene, and a type the atlas does not list.
    // compare then sets the two readings side by side and writes a judge manifest per batch with something to settle.
    def types    = (meta.study_types ?: '').tokenize(';').collect { t -> " --study-type ${sq(t)}" }.join('')
    """
    in-scratch-root --atlas ${sq(atlas)} --gene '${meta.gene}' ${from} \\
        --run '${meta.run_id}' --dest state_out --network ${cassette} \\
        -- chd-curator merge '${meta.gene}' --run '${meta.run_id}'${types} --root root \\
        :: chd-curator compare '${meta.gene}' --run '${meta.run_id}' --root root \\
        :: chd-curator read-requests '${meta.gene}' --run '${meta.run_id}' --role judge --out judge-requests.jsonl --root root
    mkdir judge-rows
    # split is not run on an empty file. GNU coreutils split 8.32 writes no output file for an empty input (measured here
    # with the same options), so this guard changes nothing under it; it is kept for a split that writes one empty file for
    # empty input (not measured: no such split is available here), because an empty row file reaches JUDGE_PAGE's JSON parse
    # as "Text must not be null or empty" for a gene with nothing to judge
    if [ -s judge-requests.jsonl ]; then
        split -l 1 -a 3 -d --additional-suffix=.jsonl judge-requests.jsonl judge-rows/row-
    fi
    """
}
