//
// The triage screen on the site's own backend (route `ask`). One of three small subworkflows, one per route,
// each running its process as TRIAGE_SCREEN, so a trace row and curator's `report` see one name whatever the route.
//
include { TRIAGE_SCREEN } from '../../../modules/local/triage_screen'

workflow SCREEN_ASK {

    take:
    ch_requests   // channel: [ meta, requests ]
    atlas
    site_config
    answer_cache

    main:
    TRIAGE_SCREEN(ch_requests, atlas, site_config, answer_cache)

    emit:
    answers = TRIAGE_SCREEN.out.answers   // channel: [ meta, answers ]
}
