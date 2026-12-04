//
// READ: from a gene's triaged papers to the judges' manifests. TEXTS, BATCH, then per batch EXTRACT and
// BLIND_READ side by side, MERGE once per gene on every state, and COMPARE.
//
include { TEXTS      } from '../../../modules/local/texts'
include { BATCH      } from '../../../modules/local/batch'
include { EXTRACT    } from '../../../modules/local/extract'
include { BLIND_READ } from '../../../modules/local/blind_read'
include { MERGE      } from '../../../modules/local/merge'
include { COMPARE    } from '../../../modules/local/compare'

workflow READ {

    take:
    ch_in          // channel: [ meta, state or null ]: TRIAGE's state; none for a backfill (only this module's tests run one: the samplesheet refuses it); the sheet's state at start_at batch
    atlas          // the absolute atlas path
    site_config
    answer_cache   // the absolute answer cache directory

    main:
    // start_at batch enters at BATCH with the samplesheet's state (its texts are already there); every other
    // gene enters at TEXTS (so would a backfill, which only this subworkflow's tests can feed in: the samplesheet refuses it).
    def entry = ch_in.map { meta, state -> [ meta, state ?: [] ] }.branch { meta, _state ->
        at_batch: meta.start_at == 'batch'
        at_texts: true
    }
    TEXTS(entry.at_texts, atlas)
    BATCH(TEXTS.out.state.mix(entry.at_batch), atlas)

    // one job per batch: BATCH's state and that batch's request row
    def rows = BATCH.out.rows.flatMap { meta, files ->
        files.collect { f -> [ meta, new groovy.json.JsonSlurper().parseText(f.text).key as String, f ] }
    }
    def jobs = BATCH.out.state.combine(rows, by: 0).map { meta, state, batch, f -> [ meta, batch, state, f ] }
    EXTRACT(jobs, atlas, site_config, answer_cache)
    BLIND_READ(jobs, atlas, site_config, answer_cache)

    // MERGE takes BATCH's state and every reader's. The group is complete at 2 x batches + 1 states, and
    // remainder: false drops an incomplete one, so a gene whose reader failed never reaches MERGE.
    def counts = BATCH.out.rows.map { meta, files -> [ meta, files.size() ] }
    def ch_merge = EXTRACT.out.state.mix(BLIND_READ.out.state).map { meta, _batch, state -> [ meta, state ] }
        .mix(BATCH.out.state)
        .combine(counts, by: 0)
        .map { meta, state, n -> [ groupKey(meta.gene, 2 * n + 1), meta, state ] }
        .groupTuple(remainder: false)
        .map { _key, metas, states -> [ metas[0], states.sort { x -> x.toString() } ] }
    MERGE(ch_merge, atlas)
    COMPARE(MERGE.out.state, atlas)

    emit:
    nothing        = BATCH.out.nothing                  // channel: [ meta, files ] of a gene with no paper to read: it goes no further
    state          = COMPARE.out.state                  // channel: [ meta, state ] after the comparison
    judge_requests = COMPARE.out.judge_requests         // channel: [ meta, requests ], empty when nothing is to be judged
    judge_rows     = COMPARE.out.judge_rows             // channel: [ meta, folder ] holding each of those rows as a file
    answers        = EXTRACT.out.answers.map { meta, f -> [ meta, 'extract', f ] }
        .mix(BLIND_READ.out.answers.map { meta, f -> [ meta, 'blind-read', f ] })               // channel: [ meta, role, answers ]
}
