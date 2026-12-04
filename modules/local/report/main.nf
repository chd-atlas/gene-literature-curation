process REPORT {
    tag "${meta.gene}"
    label 'process_single'

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    tuple val(meta), path(bundle, stageAs: 'package_in/*'), val(roles), path(answers, stageAs: 'answers/?/*'), path(usage, stageAs: 'usage/?/*')

    output:
    tuple val(meta), path("report.json"), path("report.md"), emit: report
    tuple val(meta), path("summary.txt"), emit: summary

    script:
    def files   = answers instanceof List ? answers : [answers]
    def sidecars = (usage instanceof List ? usage : [usage]).findAll { x -> x }
    def given   = [ roles, files ].transpose().collect { role, file -> "--answers '${role}=${file}'" }.join(' ')
    def local   = sidecars.collect { x -> "--local-usage '${x}'" }.join(' ')
    // The run's trace file is read by path while it is written (CHD_PIPELINE_TRACE, set in nextflow.config; never staged, so it is
    // not part of the cache key). It names every gene's tasks. gene-trace keeps this gene's finished model tasks; with none (no trace
    // file, or no row of this gene yet, or a kept row with no value: gene-trace exits 4 and writes no file) --trace is omitted: the report's wall seconds read `-` (measured), and the task says
    // in summary.txt that the wall time was not measured. Nothing is guessed.
    """
    # report reads a run folder by its place, <root>/local/literature/runs/<SYMBOL>/<run id>, and resolves links
    # first, so the package's run is copied there (a link would resolve back out of that layout)
    mkdir -p report-root/local/literature/runs/'${meta.gene}'
    cp -rL package_in/run report-root/local/literature/runs/'${meta.gene}'/'${meta.run_id}'
    TRACE_ARG=""
    WHY="no trace row of ${meta.gene}"
    rc=0
    gene-trace "\${CHD_PIPELINE_TRACE:-}" '${meta.gene}' gene-trace.txt 2> gene-trace.err || rc=\$?
    cat gene-trace.err >&2
    if [ "\$rc" -eq 0 ]; then TRACE_ARG="--trace gene-trace.txt"; fi
    if [ "\$rc" -eq 4 ]; then WHY="\$(cat gene-trace.err)"; fi
    chd-curator report --run-dir 'report-root/local/literature/runs/${meta.gene}/${meta.run_id}' ${given} \$TRACE_ARG ${local} --out-dir . | tee summary.txt
    if [ -z "\$TRACE_ARG" ]; then echo "wall time not measured: \$WHY" | tee -a summary.txt; fi
    """
}
