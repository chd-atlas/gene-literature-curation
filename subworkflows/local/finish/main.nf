//
// FINISH: a gene's package and its report. PACKAGE needs every answers file of the gene, REPORT the package.
//
include { PACKAGE } from '../../../modules/local/package'
include { REPORT  } from '../../../modules/local/report'

workflow FINISH {

    take:
    ch_state       // channel: [ meta, state ] holding the review page
    ch_base        // channel: [ meta, base.json text ]: BASE's file, as text
    ch_answers     // channel: [ meta, role, answers ], one per answers file of every role
    ch_usage       // channel: [ meta, sidecar ]: a local model's usage, none on the ask route
    atlas          // the absolute atlas path

    main:
    // The answers files arrive as the roles finish and grouping waits until every one has: the state of a gene
    // reaches this point only after its last model task, and its answers are all out by then. Sorted by role and
    // path, so the cache key does not depend on which file arrived first.
    def answers = ch_answers.map { meta, role, f -> [ meta.gene, role, f ] }
        .groupTuple()
        .map { gene, roles, files ->
            def pairs = [ roles, files ].transpose().sort { a, b -> a[0] <=> b[0] ?: a[1].toString() <=> b[1].toString() }
            [ gene, pairs*.getAt(0), pairs*.getAt(1) ]
        }
    def usage = ch_usage.map { meta, f -> [ meta.gene, f ] }
        .groupTuple()
        .map { gene, files -> [ gene, files.sort { it.toString() } ] }

    def ch_package = ch_state.map { meta, state -> [ meta.gene, meta, state ] }
        .join(ch_base.map { meta, text -> [ meta.gene, text ] })
        .join(answers)
        .map { _gene, meta, state, base, roles, files -> [ meta, state, base, roles, files ] }
    PACKAGE(ch_package, atlas)

    def ch_report = PACKAGE.out.bundle.map { meta, bundle_dir -> [ meta.gene, meta, bundle_dir ] }
        .join(answers)
        .join(usage, remainder: true)
        .map { _gene, meta, bundle_dir, roles, files, sidecars -> [ meta, bundle_dir, roles, files, sidecars ?: [] ] }
    REPORT(ch_report)

    emit:
    bundle  = PACKAGE.out.bundle   // channel: [ meta, package folder ]
    report  = REPORT.out.report     // channel: [ meta, report.json, report.md ]
}
