//
// The triage screen on a local server run in the pipeline's llama container (route `llama`), as TRIAGE_SCREEN.
//
include { LLAMA_ASK as TRIAGE_SCREEN } from '../../../modules/local/llama_ask'

workflow SCREEN_LLAMA {

    take:
    ch_requests   // channel: [ meta, requests ]
    atlas
    site_config
    answer_cache

    main:
    // the module refuses (exit 2) when params.local_model_file is unset, so an empty model input is safe here
    TRIAGE_SCREEN(ch_requests, atlas, site_config, answer_cache, params.local_model_file ? file(params.local_model_file) : [])

    emit:
    answers     = TRIAGE_SCREEN.out.answers       // channel: [ meta, answers ]
    local_usage = TRIAGE_SCREEN.out.local_usage   // channel: [ meta, sidecar ]: the local core-hours the report reads
}
