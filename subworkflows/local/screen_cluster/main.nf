//
// The triage screen as a job on a cluster over ssh (route `cluster`), as TRIAGE_SCREEN. The process has no
// container, and is meant for the local executor: its `cluster_ssh` label sets none, so a site's config must.
//
include { CLUSTER_ASK as TRIAGE_SCREEN } from '../../../modules/local/cluster_ask'

workflow SCREEN_CLUSTER {

    take:
    ch_requests   // channel: [ meta, requests ]
    atlas
    site_config
    answer_cache

    main:
    TRIAGE_SCREEN(ch_requests, atlas, site_config, answer_cache)

    emit:
    answers     = TRIAGE_SCREEN.out.answers       // channel: [ meta, answers ]
    local_usage = TRIAGE_SCREEN.out.local_usage   // channel: [ meta, sidecar ]: the local core-hours the report reads
}
