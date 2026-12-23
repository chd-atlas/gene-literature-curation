//
// JUDGE_PAGE: from COMPARE's judge manifests to a review page. Per judge row JUDGE, per gene ASSEMBLE on COMPARE's
// state and every judge's, then PLACE, CHECKS and PAGE. (Named for what it does after JUDGE: the process JUDGE keeps
// its name, which curator's report matches.)
//
include { ASK_BATCH as JUDGE } from '../../../modules/local/ask_batch'
include { ASSEMBLE } from '../../../modules/local/assemble'
include { PLACE    } from '../../../modules/local/place'
include { CHECKS   } from '../../../modules/local/checks'
include { PAGE     } from '../../../modules/local/page'

workflow JUDGE_PAGE {

    take:
    ch_state       // channel: [ meta, state ] after COMPARE
    ch_requests    // channel: [ meta, judge-requests.jsonl ]: one row per judge manifest, empty when there is none
    ch_rows        // channel: [ meta, folder ]: each of those rows as a file of its own
    atlas          // the absolute atlas path
    site_config
    answer_cache   // the absolute answer cache directory
    reviewer       // the reviewer's name, shown on the page

    main:
    // one job per judge row: COMPARE's state and that row
    def jobs = ch_state.combine(ch_rows, by: 0).flatMap { meta, state, folder ->
        folder.listFiles().sort { x -> x.name }.collect { f -> [ meta, new groovy.json.JsonSlurper().parseText(f.text).key as String, state, f ] }
    }
    JUDGE(jobs, 'judge', atlas, site_config, answer_cache)

    // ASSEMBLE takes COMPARE's state and every judge's: a group is complete at rows + 1 states, and remainder: false
    // drops an incomplete one, so a gene whose judge failed never reaches ASSEMBLE (it would assemble without that
    // judge's findings and look finished). A gene with no judge row has a group of one.
    def counts = ch_requests.map { meta, f -> [ meta, f.readLines().count { x -> x.trim() } ] }
    def ch_assemble = ch_state.mix(JUDGE.out.state.map { meta, _batch, state -> [ meta, state ] })
        .combine(counts, by: 0)
        .map { meta, state, n -> [ groupKey(meta.gene, n + 1), meta, state ] }
        .groupTuple(remainder: false)
        .map { _key, metas, states -> [ metas[0], states.sort { x -> x.toString() } ] }
    ASSEMBLE(ch_assemble, atlas)
    PLACE(ASSEMBLE.out.state, atlas)
    CHECKS(PLACE.out.state, atlas)
    PAGE(CHECKS.out.state, atlas, reviewer)

    emit:
    state   = PAGE.out.state                                        // channel: [ meta, state ] holding the review page
    answers = JUDGE.out.answers.map { meta, f -> [ meta, 'judge', f ] }   // channel: [ meta, role, answers ]
}
