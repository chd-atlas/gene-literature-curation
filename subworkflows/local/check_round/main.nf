//
// One round of the triage check. A process may be called once per workflow, so the follow-up round is this
// subworkflow included a second time under another name; the process inside keeps the name TRIAGE_CHECK.
//
include { TRIAGE_CHECK } from '../../../modules/local/triage_check'

workflow CHECK_ROUND {

    take:
    ch_requests   // channel: [ meta, requests ]
    atlas
    site_config
    answer_cache

    main:
    TRIAGE_CHECK(ch_requests, atlas, site_config, answer_cache)

    emit:
    answers = TRIAGE_CHECK.out.answers   // channel: [ meta, answers ]
}
