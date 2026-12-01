include { sq } from '../shell_quote'

process RUN_STATUS {
    tag "${message.toString().split(': ')[0]}"   // "<n> of <m> gene(s) failed"
    // The run's exit status (workflows/gene-literature-curation.nf): the workflow runs this task only when a samplesheet gene
    // ended `failed`, once every gene's path has ended, and the task exits 1 with the message naming those genes. Its own
    // errorStrategy 'finish' outranks conf/base.config's, which ignores exit 1 (a process's directive outranks a process
    // setting with no selector), so the run fails; and under `finish` the files still being published are published in
    // full. Measured on 25.10.4 with a toy pipeline whose config ignored exit 1 as base.config does: a task like this one,
    // after a file of 838,860,800 bytes published in copy mode, gave exit 1 and the whole file in 2 runs of 2, where the
    // run aborted from an operator (how this pipeline set its exit status before) gave exit 1 and 691,240,960 and
    // 698,806,272 bytes of it. The task only prints, so it runs on the local executor and in no container.
    executor 'local'
    errorStrategy 'finish'
    cpus 1
    memory 1.GB

    input:
    val message

    script:
    """
    printf '%s\\n' ${sq(message)} >&2
    exit 1
    """
}
