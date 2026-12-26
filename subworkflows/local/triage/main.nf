//
// TRIAGE: from a gene to its hits decided. SEARCH (which writes the triage requests), the screen (a route per site), the
// combine, the check, a follow-up check when the combine still owes one, and APPLY.
//
include { SEARCH                                                              } from '../../../modules/local/search'
include { TRIAGE_COMBINE; TRIAGE_COMBINE as TRIAGE_COMBINE_CHECKED
          TRIAGE_COMBINE as TRIAGE_COMBINE_FOLLOWED_UP                        } from '../../../modules/local/triage_combine'
include { TRIAGE_APPLY                                                        } from '../../../modules/local/triage_apply'
include { SCREEN_ASK                                                          } from '../screen_ask'
include { SCREEN_CLUSTER                                                      } from '../screen_cluster'
include { CHECK_ROUND as CHECK_FIRST; CHECK_ROUND as CHECK_FOLLOWUP           } from '../check_round'
include { screenErrorsWarning                                                 } from '../utils_nfcore_gene-literature-curation_pipeline'

workflow TRIAGE {

    take:
    ch_in          // channel: [ meta, state or [] ], one per gene (shadow and run_id set); [] searches from the atlas's own files
    atlas          // the absolute atlas path
    site_config
    answer_cache   // the absolute answer cache directory

    main:
    SEARCH(ch_in, atlas)

    // A gene with no pending hit never reaches a model step: its (empty) requests file goes straight to the
    // combine, which writes a decisions file with nothing in it, and APPLY applies nothing.
    def requests = SEARCH.out.requests.branch { _meta, f ->
        pending: f.size() > 0
        none: true
    }

    def ch_screen
    def ch_usage = channel.empty()   // [ meta, sidecar ]: only the cluster route writes one
    if (params.screen_route == 'cluster') {
        SCREEN_CLUSTER(requests.pending, atlas, site_config, answer_cache)
        ch_screen = SCREEN_CLUSTER.out.answers
        ch_usage  = SCREEN_CLUSTER.out.local_usage
    }
    else if (params.screen_route == 'ask') {
        SCREEN_ASK(requests.pending, atlas, site_config, answer_cache)
        ch_screen = SCREEN_ASK.out.answers
    }
    else {
        error("--screen_route must be 'ask' or 'cluster', not '${params.screen_route}'")   // reached only with --validate_params false
    }

    ch_screen.subscribe { meta, answers ->
        def warning = screenErrorsWarning(meta.gene, answers)
        if (warning) {
            log.warn warning
        }
    }

    // [ meta, requests, screen answers or [] ]. `remainder: true` keeps a gene whose screen task failed and was ignored
    // (exit 1 or 75; conf/base.config), which arrives with no third element. In shadow the check decides every hit and the
    // screen's answers are only the record, so that gene goes on with none; out of shadow it is dropped, as a gene whose
    // screen failed always was. An answers file with no pending item (a null second element) is never passed on.
    def ch_base = requests.pending.join(ch_screen, remainder: true)
        .filter { _meta, f, _scr -> f != null }
        .filter { meta, _f, scr -> scr != null || meta.shadow in [true, 'true'] }
        .map { meta, f, scr -> [ meta, f, scr ?: [] ] }
        .mix(requests.none.map { meta, f -> [ meta, f, [] ] })

    // round 0: the combine with no check yet. Its owed requests are the check's first requests.
    TRIAGE_COMBINE(ch_base.map { meta, req, scr -> [ meta, req, scr, [] ] })
    def owed0 = TRIAGE_COMBINE.out.check_requests.branch { _meta, f ->
        owed: f.size() > 0
        settled: true
    }
    CHECK_FIRST(owed0.owed, atlas, site_config, answer_cache)

    // round 1: the combine with the check. What it still owes (a check that errored, or an audit miss that
    // escalated a class) is asked once more.
    def ch_checked = ch_base.join(CHECK_FIRST.out.answers)
    TRIAGE_COMBINE_CHECKED(ch_checked.map { meta, req, scr, c1 -> [ meta, req, scr, [ c1 ] ] })
    def owed1 = TRIAGE_COMBINE_CHECKED.out.check_requests.branch { _meta, f ->
        owed: f.size() > 0
        settled: true
    }
    CHECK_FOLLOWUP(owed1.owed, atlas, site_config, answer_cache)

    // round 2: every check file. A gene still awaiting after this fails at APPLY (exit 1, content).
    TRIAGE_COMBINE_FOLLOWED_UP(ch_checked.join(CHECK_FOLLOWUP.out.answers).map { meta, req, scr, c1, c2 -> [ meta, req, scr, [ c1, c2 ] ] })

    def ch_decisions = TRIAGE_COMBINE.out.decisions.join(owed0.settled).map { meta, d, _f -> [ meta, d ] }
        .mix(TRIAGE_COMBINE_CHECKED.out.decisions.join(owed1.settled).map { meta, d, _f -> [ meta, d ] })
        .mix(TRIAGE_COMBINE_FOLLOWED_UP.out.decisions)

    TRIAGE_APPLY(SEARCH.out.state.join(ch_decisions), atlas)

    emit:
    local_usage = ch_usage                          // channel: [ meta, sidecar ] of a cluster screen; empty on the ask route
    state     = TRIAGE_APPLY.out.state                  // channel: [ meta, state ] after the decisions are applied
    decisions = ch_decisions                            // channel: [ meta, decisions.json ], the file APPLY read
    answers   = ch_screen.map { meta, f -> [ meta, 'triage-screen', f ] }
        .mix(CHECK_FIRST.out.answers.map { meta, f -> [ meta, 'triage-check', f ] })
        .mix(CHECK_FOLLOWUP.out.answers.map { meta, f -> [ meta, 'triage-check', f ] })   // channel: [ meta, role, answers ]
}
