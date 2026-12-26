//
// Subworkflow with functionality specific to the chd-atlas/gene-literature-curation pipeline
//

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { UTILS_NFSCHEMA_PLUGIN     } from '../../nf-core/utils_nfschema_plugin'
include { samplesheetToList         } from 'plugin/nf-schema'
include { paramsHelp                } from 'plugin/nf-schema'
include { completionSummary         } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NFCORE_PIPELINE     } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NEXTFLOW_PIPELINE   } from '../../nf-core/utils_nextflow_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW TO INITIALISE PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_INITIALISATION {

    take:
    version           // boolean: Display version and exit
    validate_params   // boolean: Boolean whether to validate parameters against the schema at runtime
    monochrome_logs   // boolean: Do not use coloured log outputs
    nextflow_cli_args //   array: List of positional nextflow CLI args
    outdir            //  string: The output directory where the results will be saved
    input             //  string: Path to input samplesheet
    gene              //  string: One gene symbol, instead of the samplesheet
    site_config       //  string: The site file (a default of the configuration, or --site_config), or null
    help              // boolean: Display help message and exit
    help_full         // boolean: Show the full help message
    show_hidden       // boolean: Show hidden parameters in the help message

    main:

    ch_versions = channel.empty()

    //
    // Print version and exit if required and dump pipeline parameters to JSON file
    //
    UTILS_NEXTFLOW_PIPELINE (
        version,
        true,
        outdir,
        false   // no conda channel check: the environment file names conda-forge only, so nf-core's conda-forge+bioconda check would warn falsely
    )

    //
    // Validate parameters and generate parameter summary to stdout
    //

    def before_text = ""
    def after_text = ""
    if (monochrome_logs) {
        before_text = before_text.replaceAll(/\033\[[0-9;]*m/, '')
    }

    // The run's own start-up refusals, before the schema's: each names the action that fixes it. Not for a help request.
    // The site file is the one of the configuration (nextflow.config): --site_config, else $CHD_CURATOR_SITE, else curator's
    // default path, when that file exists.
    if (!help && !help_full) {
        if (!site_config) {
            def named = System.getenv('CHD_CURATOR_SITE')
            if (named) {
                error "CHD_CURATOR_SITE names ${named}, which is not a file: fix the variable (or unset it), run `chd-curator site-init` to write a site file, or pass --site_config <site.yaml>"
            }
            error "no site file: run `chd-curator site-init` to write one, or pass --site_config <site.yaml>"
        }
        def problem = siteFileProblem(site_config)
        if (problem) {
            def fix = new File(site_config.toString()).isFile() ? "run `chd-curator check-setup --site ${site_config}` to see what is wrong with it" : "pass the path of an existing site file"
            error "the site file ${site_config} ${problem}: ${fix}"
        }
        if (gene && input) {
            error "--gene and --input are exclusive: pass one"
        }
        if (params.study_types && input) {
            error "--study_types goes with --gene: a samplesheet names each gene's study types in its study_types column"
        }
        if (!gene && !input) {
            error "neither --gene nor --input: pass --gene <SYMBOL> or --input <samplesheet.csv>"
        }
        // the samplesheet's own gene pattern (assets/schema_input.json), checked first: a malformed --gene gets no run folder
        // either (nextflow.config), and "no run folder" would send the user to the site file instead of to the gene
        if (gene && !(gene.toString() ==~ /[A-Za-z0-9][A-Za-z0-9._-]*/)) {
            error "--gene '${gene}' is not a gene symbol: give a symbol as typed (approved, alias or previous), with no spaces or quotes"
        }
        if (!outdir) {
            // --gene puts the run in <results>/<SYMBOL> (nextflow.config), so a missing folder there is a site file without `results`;
            // a samplesheet has no one gene to name a folder after, and runs of different genes must not share one
            // (a run deletes pipeline_info/genes.tsv and failed_tasks.tsv in it and rewrites curator_version.txt)
            error input ? "--input needs --outdir <folder>: a samplesheet run has no single gene to name its folder after (--gene alone writes to <results>/<SYMBOL>, with results from the site file)"
                        : "no run folder: pass --outdir <folder>, or add `results: <folder>` to the site file ${site_config} (the run then goes to <results>/<SYMBOL>)"
        }
    }

    command = "nextflow run ${workflow.manifest.name} -profile conda --gene <SYMBOL>   (the reviewer, atlas and results folder come from the site file, and the run lands in <results>/<SYMBOL>; or --input samplesheet.csv --outdir <OUTDIR> --atlas <atlas checkout> --site_config <site.yaml> --reviewer '<name>')"

    UTILS_NFSCHEMA_PLUGIN (
        workflow,
        validate_params,
        null,
        help,
        help_full,
        show_hidden,
        before_text,
        after_text,
        command,
        null
    )

    //
    // Check config provided to the pipeline
    //
    UTILS_NFCORE_PIPELINE (
        nextflow_cli_args
    )

    //
    // Create channel from input file provided through params.input
    //

    // One row per gene: [ meta(gene, start_at), state folder or null ]. The `mode` column has one value, new, so it is not
    // carried on.
    // Every rule the schema can express is refused here, before any process runs.
    // --gene is a samplesheet of one row, written to a temporary file and read through the same schema, so the gene's
    // pattern is the samplesheet's own and the row is built by the one code path below.
    def sheet = input
    if (gene) {
        def tmp = File.createTempFile('gene-', '.csv')
        tmp.deleteOnExit()
        tmp.text = geneSheet(gene, params.study_types)
        sheet = tmp.toString()
    }
    ch_samplesheet = channel
        .fromList(samplesheetToList(sheet, "${projectDir}/assets/schema_input.json"))
        .map { row -> [ rowMeta(row[0]), row.size() > 1 && row[1] ? row[1] : null ] }

    emit:
    samplesheet = ch_samplesheet
    versions    = ch_versions
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW FOR PIPELINE COMPLETION
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_COMPLETION {

    take:
    monochrome_logs // boolean: Disable ANSI colour codes in log output

    main:

    //
    // Completion email and summary
    //
    workflow.onComplete {

        completionSummary(monochrome_logs)

    }

    workflow.onError {
        log.error "Pipeline failed. Please refer to troubleshooting docs for common issues: https://nf-co.re/docs/running/troubleshooting"
    }
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

//
// What is wrong with the shape of the site file, or null. nextflow.config reads the file null-safely (a file of the wrong shape
// yields no defaults rather than a Nextflow stack trace), so this is where the run stops, naming the file. It judges shape
// only: curator's own check-setup judges the values.
//
def siteFileProblem(path) {
    if (!new File(path.toString()).isFile() || !new File(path.toString()).canRead()) {
        return "does not exist or cannot be read"
    }
    def site
    try {
        site = new org.yaml.snakeyaml.Yaml().load(new File(path.toString()).text)
    } catch (Exception _e) {
        return "is not valid YAML"
    }
    if (!(site instanceof Map)) {
        return "is not a mapping of sections"
    }
    def wrong = [ 'roles', 'cluster' ].findAll { k -> site[k] != null && !(site[k] instanceof Map) }
    wrong += [ 'reviewer', 'atlas', 'results' ].findAll { k -> site[k] instanceof Map || site[k] instanceof Collection }
    if (site.cluster instanceof Map && site.cluster.modules instanceof Map) {
        wrong << 'cluster.modules'
    }
    return wrong ? "has a section of the wrong shape (${wrong.join(', ')})" : null
}

//
// The checks that need the atlas's own answer about each gene (PREFLIGHT's preflight.json).
// Takes every samplesheet row in order. Returns [ error: <message> ] for the first refusal,
// naming the 1-based row and the column, or [ rows: [ [ meta, state ], ... ] ] with `gene` set
// to the approved symbol and `shadow` and `run_id` added. The caller throws the message: an
// exception thrown inside an imported function reaches the user as an InvocationTargetException
// with the message hidden in the log.
//
def checkRows(rows, preflight, run_id, atlas, allow_multi = false) {
    def genes = new groovy.json.JsonSlurper().parseText(preflight.text)
    def seen  = [:]
    def out   = []
    // the first refusal ends the walk: no later row is looked at once one is set
    def error = null
    rows.eachWithIndex { row, i ->
        if (error) {
            return
        }
        def n        = i + 1
        def meta     = row[0]
        def state    = row[1]
        def approved = genes.genes[meta.typed]
        if (!approved) {
            error = "row ${n}, column 'gene': '${meta.typed}' was not resolved by the atlas"
            return
        }
        if (seen.containsKey(approved)) {
            error = "row ${n}, column 'gene': '${meta.typed}' is ${approved}, which row ${seen[approved]} already names"
            return
        }
        seen[approved] = n
        if (state) {
            def problem = checkStateFolder(n, approved, file(state), run_id, file(atlas))
            if (problem) {
                error = problem
                return
            }
        }
        out << [ meta + [ gene: approved, shadow: genes.shadow, run_id: run_id, key_env: keyEnv(genes.roles) ], state ]
    }
    if (error) {
        return [ error: error ]
    }
    // after the row checks, so a sheet that names one gene twice is told that, not that it lists two genes
    if (out.size() > 1 && !allow_multi) {
        return [ error: "the samplesheet lists ${out.size()} genes. The packages of one run share one base, so once the first is integrated and has changed the shared files (curation/publications.yaml, curation/.id_registry.yaml) `chd-curator integrate` refuses the others: run each gene separately (one gene per samplesheet). To run several genes in one run anyway, set --allow_multi_gene_runs" ]
    }
    return [ rows: out ]
}

//
// The pipeline never writes the atlas, so no place a run writes may lie inside it: `named` maps each argument
// (`--outdir`, `--answer_cache`, `-work-dir`; only the ones given), and `the launch folder` (where Nextflow keeps its log,
// history and task cache), to its path. Returns null, or the message for the first one inside `atlas`: give an argument
// outside it, or launch from a folder outside it. A path is compared as an absolute, normalised path whose longest
// existing ancestor has its symbolic links resolved (a folder not yet created, beneath a link into the atlas, is inside
// it), by `Path.startsWith`, never by string prefix (`<atlas>-out` is not inside `<atlas>`).
//
def outsideAtlas(atlas, named) {
    def root = resolvedPath(atlas)
    def inside = named.find { _name, path -> resolvedPath(path).startsWith(root) }
    if (!inside) {
        return null
    }
    def remedy = inside.key.startsWith('-') ? "Give a ${inside.key} outside it" : 'Launch the run from a folder outside it'
    // a link or a dotted path hides where the place really is: say both when they differ
    def real = resolvedPath(inside.value).toString()
    def resolves = real == inside.value.toString() ? '' : " (${inside.key} resolves to ${real})"
    return "${inside.key} ${inside.value} is inside --atlas ${atlas}${resolves}: the pipeline never writes the atlas. ${remedy}".toString()
}

def resolvedPath(path) {
    return realUpTo(java.nio.file.Paths.get(path.toString()).toAbsolutePath().normalize(), 0)
}

// The longest existing ancestor with its links resolved, then the rest of the path beneath it. A link whose target does not
// exist (Files.exists follows links, so it says no) is followed by hand, its target read against the folder that holds the
// link: Nextflow would create that target on writing, wherever it points. A chain of links past 40 (a loop) is taken as the
// link's own name. The count is carried into each parent's walk too: restarted at 0 there, two links that point into each
// other's folders (`a -> b/x`, `b -> a/y`) never reached 40 and overflowed the stack.
def realUpTo(full, depth) {
    if (java.nio.file.Files.exists(full)) {
        return full.toRealPath()
    }
    def parent = full.getParent()
    if (parent != null && depth < 40 && java.nio.file.Files.isSymbolicLink(full)) {
        return realUpTo(realUpTo(parent, depth).resolve(java.nio.file.Files.readSymbolicLink(full)).normalize(), depth + 1)
    }
    return parent == null ? full : realUpTo(parent, depth).resolve(full.getFileName())
}

//
// A -resume reuses the tasks an earlier attempt cached. `earlier` is what readCuratorRecord found of
// `pipeline_info/curator_version.txt` in this run's --outdir: null when there is no such file, the file's text (possibly
// empty), or the exception thrown by a file that exists but cannot be read. It names the curator of the last run whose start-up
// checks passed in that --outdir. `current` is the text PREFLIGHT wrote this run. Returns null, or the refusal: for a resume
// whose record names another curator, and for a resume that finds no usable record (none, an empty one or an unreadable one: a
// new --outdir, an interrupted write, a permission), which cannot check which curator its cached tasks came from. Not a
// resume: nothing is reused. The texts are compared without surrounding whitespace.
//
def checkCuratorVersion(earlier, current, resumed) {
    if (!resumed) {
        return null
    }
    def tail = 'so it cannot check which curator its cached tasks came from. Resume with the --outdir of the run it resumes, or start a new run without -resume'
    if (earlier == null) {
        return "this -resume finds no pipeline_info/curator_version.txt in its --outdir, ${tail}".toString()
    }
    if (earlier instanceof Throwable) {
        return "this -resume cannot read pipeline_info/curator_version.txt in its --outdir (${earlier.getClass().getName()}), ${tail}".toString()
    }
    if (earlier.toString().trim().isEmpty()) {
        return "this -resume finds pipeline_info/curator_version.txt in its --outdir empty, ${tail}".toString()
    }
    if (earlier.toString().trim() == current.toString().trim()) {
        return null
    }
    return "this -resume runs ${current.toString().trim()} but the earlier attempt ran ${earlier.toString().trim()} (pipeline_info/curator_version.txt), and its cached tasks came from that curator. Resume with ${earlier.toString().trim()}, or start a new run with a new --outdir".toString()
}

//
// The record of the last curator in this --outdir, read once and never thrown: null when the file does not exist, its text
// when it does (an empty file gives ''), and the exception when it exists but cannot be read, so that checkCuratorVersion can
// name it, for a resume, instead of the run stopping on a raw IOException (a run that is not a resume does not need it).
//
def readCuratorRecord(path) {
    if (!path.exists()) {
        return null
    }
    try {
        return path.text
    } catch (Exception e) {
        return e
    }
}

//
// What `--outdir` already holds for each gene of the run (genes: the approved symbols). Every gene's results are
// published into `<outdir>/<gene>/`, and a folder an earlier run left there would sit beside this run's outcome:
// a package, `proposal/` and `package.json` of an earlier run next to a gene that now has nothing to read, and
// `chd-curator integrate` could take the earlier package. A run that is not a `-resume` is refused when any
// such folder exists. A `-resume` moves it to `<outdir>/superseded/<started>/<gene>/` (cached tasks publish
// their outputs again into the emptied place) and never deletes it. `started` is the run's start time in UTC,
// `yyyyMMdd'T'HHmmss'Z'`. Nothing is moved unless every destination is free. Returns [ error: <message> ] or
// [ moved: [ [ from, to ], ... ] ] (empty when there was nothing to move); the caller throws the message and logs
// one warning per move (see checkRows for why the caller throws).
//
def checkOutdir(genes, outdir, resumed, started) {
    def root = java.nio.file.Paths.get(outdir.toString())
    def held = genes.findAll { gene -> java.nio.file.Files.exists(root.resolve(gene.toString())) }
    if (!held) {
        return [ moved: [] ]
    }
    if (!resumed) {
        def names = held.collect { gene -> "${root.resolve(gene.toString())}/".toString() }.join(', ')
        return [ error: "${names} holds an earlier run's results: this run would publish beside them, and `chd-curator integrate` could take the earlier package. Move ${held.size() > 1 ? 'those folders' : 'that folder'} out of --outdir (integrate its package first if you want it), or give a new --outdir; a -resume moves it aside itself" ]
    }
    def plan = held.collect { gene -> [ root.resolve(gene.toString()), root.resolve('superseded').resolve(started.toString()).resolve(gene.toString()) ] }
    def taken = plan.find { pair -> java.nio.file.Files.exists(pair[1]) }
    if (taken) {
        return [ error: "this -resume would move ${taken[0]} to ${taken[1]}, which already exists. Move one of them" ]
    }
    def moved = []
    def failure = null
    plan.each { pair ->
        if (failure) {
            return
        }
        try {
            java.nio.file.Files.createDirectories(pair[1].getParent())
            java.nio.file.Files.move(pair[0], pair[1])
            moved << [ pair[0].toString(), pair[1].toString() ]
        } catch (Exception e) {
            failure = "this -resume could not move ${pair[0]} to ${pair[1]} (${e.getClass().getName()}); nothing was deleted. Move that folder yourself, or give another --outdir"
        }
    }
    if (failure) {
        return [ error: failure ]
    }
    return [ moved: moved ]
}

//
// The Nextflow secret each model role's process receives, as PREFLIGHT read it from the site with
// curator's own loader: role -> key name, for the roles whose backend names a key. A claude_code
// role is given none. The `secret` directives in conf/modules.config read this from `meta` and
// nowhere else, so no second reader of the site file exists.
//
def keyEnv(roles) {
    return roles.findAll { _name, role -> role.key_env && role.kind != 'claude_code' }.collectEntries { name, role -> [ name, role.key_env ] }
}

//
// A state folder `chd-curator export-state` wrote (start_at batch) must be for this gene and this run, and
// must come from the same base as the atlas the run is given. Returns the refusal, or null.
//
// The gene: its literature file and its one gene folder under local/literature/runs name the approved
// symbol. The run: that gene folder holds a folder named run_id (BATCH runs `batch --run <run_id>`).
// The base: every scratch root takes the state's literature file, publications.yaml and .id_registry.yaml
// in place of the atlas's, and the proposal's recorded base is the atlas's, so a state from an older or
// newer checkout would pass integrate's base check while replacing the atlas's newer curation (approvals,
// the registry's counter, other genes' publications). The two global files must be byte-identical to the
// atlas's, the gene's literature file must be absent from the atlas or byte-identical to the state's, and each
// text folder the state holds must be absent from the atlas or an identical tree (sameTree).
//
def checkStateFolder(n, approved, state, run_id, atlas) {
    def lit   = state.resolve('curation/literature')
    def runs  = state.resolve('local/literature/runs')
    def named = []
    if (lit.isDirectory()) {
        lit.listFiles().each { f ->
            if (f.name.endsWith('.yaml')) {
                named << [ f.name - '.yaml', 'literature file' ]
            }
        }
    }
    if (!runs.isDirectory()) {
        return "row ${n}, column 'state': ${state} has no local/literature/runs folder (start_at batch needs the run)"
    }
    def dirs = runs.listFiles().findAll { x -> x.isDirectory() }
    if (dirs.size() != 1) {
        return "row ${n}, column 'state': ${state} must hold exactly one gene folder under local/literature/runs, found ${dirs.size()}"
    }
    named << [ dirs[0].name, 'gene folder' ]
    def wrong = named.find { pair -> pair[0] != approved }
    if (wrong) {
        return "row ${n}, column 'state': the ${wrong[1]} in ${state} is for ${wrong[0]}, but gene ${approved} was asked for"
    }
    if (!dirs[0].resolve(run_id.toString()).isDirectory()) {
        def have = dirs[0].listFiles().findAll { x -> x.isDirectory() }*.name.sort()
        return "row ${n}, column 'state': ${state} holds no run folder '${run_id}' for ${approved} (it holds: ${have ? have.join(', ') : 'none'}); give --run_id the state's run folder"
    }
    def differing = []
    [ 'curation/publications.yaml', 'curation/.id_registry.yaml' ].each { name ->
        def mine   = state.resolve(name).toFile()
        def theirs = atlas.resolve(name).toFile()
        if (mine.isFile() != theirs.isFile() || (mine.isFile() && sha256Hex(mine) != sha256Hex(theirs))) {
            differing << name
        }
    }
    def literature = "curation/literature/${approved}.yaml".toString()
    def inAtlas    = atlas.resolve(literature).toFile()
    def inState    = state.resolve(literature).toFile()
    if (inAtlas.isFile() && (!inState.isFile() || sha256Hex(inState) != sha256Hex(inAtlas))) {
        differing << literature
    }
    // curator's base also digests every text folder: a state's folder must be identical to the atlas's folder of the
    // same name (the same files, byte for byte), or absent from the atlas. Otherwise the package would carry the state's
    // text under the atlas's recorded digest, and integrate would replace the atlas's newer text with it.
    def textsRoot = state.resolve('local/literature/texts')
    def differingTexts = []
    if (textsRoot.isDirectory()) {
        textsRoot.listFiles().findAll { x -> x.isDirectory() }.sort { x -> x.name }.each { folder ->
            def name   = "local/literature/texts/${folder.name}".toString()
            def theirs = atlas.resolve(name)
            if (theirs.isDirectory() && !sameTree(folder, theirs)) {
                differingTexts << name
            }
        }
    }
    if (differing || differingTexts) {
        def parts = []
        if (differing) {
            parts << "these files differ from the atlas's (or one side lacks them): ${differing.join(', ')}".toString()
        }
        differingTexts.each { name -> parts << "${name} differs from --atlas's".toString() }
        return "row ${n}, column 'state': ${state} is not at the same base as --atlas ${atlas}: ${parts.join('; ')}. " +
            "The state must come from a checkout at the same base as --atlas, or integrate would replace the atlas's newer curation (or text) with the state's copies. A start_at batch works only for a gene the atlas does not hold yet (SEARCH always rewrites the gene's literature file, so a state for any other gene differs from the atlas's): start that gene from search, until curator records a state's base"
    }
    return null
}

//
// Whether two folders are identical trees: the same relative file paths, and every file byte-identical. Symbolic
// links are followed and mtimes are ignored.
//
def sameTree(a, b) {
    def mine   = treeFiles(a)
    def theirs = treeFiles(b)
    return mine.keySet() == theirs.keySet() && mine.every { rel, f -> sha256Hex(f) == sha256Hex(theirs[rel]) }
}

//
// The files under a folder, by path relative to it (symbolic links followed).
//
def treeFiles(dir) {
    def found = [:]
    dir.eachFileRecurse(groovy.io.FileType.FILES) { f -> found[dir.relativize(f).toString()] = f }
    return found
}

//
// The run id: params.run_id, else nf- plus 12 hex digits of the session id, which -resume keeps.
//
def runId(run_id, session_id) {
    return run_id ?: 'nf-' + session_id.toString().replace('-', '').take(12)
}

//
// The atlas HEAD on the launch host, or null with a warning (BASE fills a commit the curator image cannot read).
//
def atlasHead(atlas) {
    try {
        def proc = [ 'git', '-C', atlas, 'rev-parse', 'HEAD' ].execute()
        def text = proc.text.trim()
        if (proc.waitFor() == 0 && text ==~ /[0-9a-f]{40}/) {
            return text
        }
    } catch (Exception _e) {
        // fall through to the warning
    }
    log.warn "could not read the atlas HEAD with git in ${atlas}; base.json will carry a null commit when the curator image has no git"
    return null
}

//
// sha256 (hex) of a file's bytes.
//
def sha256Hex(path) {
    def md = java.security.MessageDigest.getInstance('SHA-256')
    return md.digest(path.bytes).collect { x -> String.format('%02x', x & 0xff) }.join('')
}

//
// The processes each model role runs as, as the path below the workflow's own name: every subworkflow that
// includes the process, then the process (`READ:EXTRACT` is `<prefix>:READ:EXTRACT`, whose simple name is
// `EXTRACT`). Nextflow matches a `withName` selector against the module's own name (moduleName), then the simple
// name, then this full path, so the check has to try the real ones; a role that runs in two places (the check, in two rounds) lists
// both. curator's `report` matches trace rows on the simple names, so those are fixed too, and
// tests/pipeline.nf.test compares this map with the names of a real run's trace. The screen is listed for its
// `ask` route, the one a model role runs through; the cluster route runs a local model.
//
def roleProcesses() {
    return [
        'triage-screen': [ 'TRIAGE:SCREEN_ASK:TRIAGE_SCREEN' ],
        'triage-check' : [ 'TRIAGE:CHECK_FIRST:TRIAGE_CHECK', 'TRIAGE:CHECK_FOLLOWUP:TRIAGE_CHECK' ],
        'extract'      : [ 'READ:EXTRACT' ],
        'blind-read'   : [ 'READ:BLIND_READ' ],
        'judge'        : [ 'JUDGE_PAGE:JUDGE' ],
    ]
}

//
// The simple name of a path from roleProcesses(): its last segment.
//
def simpleName(path) {
    return path.toString().tokenize(':')[-1]
}

//
// The name a model process is declared with in its module: EXTRACT, BLIND_READ and JUDGE are ASK_BATCH, included under
// three names. Nextflow lists the process under that name and applies a `withName` selector that matches it.
//
def moduleName(name) {
    return name in [ 'EXTRACT', 'BLIND_READ', 'JUDGE' ] ? 'ASK_BATCH' : name
}

//
// Whether a Nextflow secret of this name is defined. Asks the secrets provider for the entry and
// keeps only whether it exists: the value is never read into a variable, a log line or a file. A
// store that cannot be read throws; checkSite reports that as such, never as "not defined".
//
def secretDefined(name) {
    return nextflow.secret.SecretsLoader.instance.load().getSecret(name) != null
}

//
// Whether a withLabel / withName selector pattern matches a process, given its labels or its names:
// a regular expression that must match one whole value, `|` alternatives inside it, and a leading
// `!` that applies the selector when NO value matches (measured on Nextflow 25.10.4: a process
// labelled a and b is not selected by `withLabel: '!a'`).
//
def selectorMatches(pattern, values) {
    def negated = pattern.startsWith('!')
    def regex   = negated ? pattern.substring(1).trim() : pattern   // Nextflow ignores a space after the `!` (measured)
    // `values` is a process's labels for a withLabel selector, and one name (the module's own, the simple or the qualified, each its own
    // step in executorOf) for a withName selector, so `any` only ranges over several values for labels: a `!a` selector is not applied to a
    // process labelled a and b (the measured Nextflow behaviour above)
    def hit     = values.any { x -> x ==~ regex }
    return negated ? !hit : hit
}

//
// The executor one process gets from a session's `process` config scope, or null when it cannot be
// decided (an executor that is not a plain string, a selector whose regular expression does not
// compile). `names` is [ simple name, fully qualified name ], with the module's own name before them for a process
// included under another one (moduleName). The order, each step measured on
// Nextflow 25.10.4: the `executor.name` setting, else the NXF_EXECUTOR variable, else local (the
// `executor` scope's name beats the variable: NXF_EXECUTOR=local with `executor.name = 'slurm'` ran
// under slurm); then the generic `process.executor`, which beats both (local with
// `executor.name = 'slurm'` ran locally); then the withLabel selectors; then the withName selectors
// tried against the MODULE's own name; then against the SIMPLE name; then against the QUALIFIED name, so a
// qualified match beats a simple one, and a simple one the module's, wherever each is declared (a `!X` selector
// therefore always matches the qualified name of X itself, and the module's name when X is another name for it).
// Within a step a later selector wins.
//
def executorOf(names, labels, process_scope, env_executor, executor_scope = null) {
    def scope = process_scope ?: [:]
    def exec  = env_executor ?: 'local'
    if (executor_scope instanceof Map && executor_scope.containsKey('name')) {
        if (!(executor_scope.name instanceof CharSequence)) {
            return null
        }
        exec = executor_scope.name.toString()
    }
    if (scope.containsKey('executor')) {
        if (!(scope.executor instanceof CharSequence)) {
            return null
        }
        exec = scope.executor.toString()
    }
    def steps = [ [ 'withLabel', labels.collect { x -> x as String } ] ] + names.collect { x -> [ 'withName', [ x as String ] ] }
    // a selector whose executor is not a plain string ends the walk: nothing after it is looked at
    def undecided = false
    try {
        steps.each { step ->
            scope.entrySet().each { entry ->
                if (undecided) {
                    return
                }
                def key = entry.key.toString()
                if (!key.startsWith(step[0] + ':') || !(entry.value instanceof Map)) {
                    return
                }
                def pattern = key.substring(step[0].size() + 1).trim()
                if (selectorMatches(pattern, step[1]) && entry.value.containsKey('executor')) {
                    if (!(entry.value.executor instanceof CharSequence)) {
                        undecided = true
                        return
                    }
                    exec = entry.value.executor.toString()
                }
            }
        }
    } catch (java.util.regex.PatternSyntaxException _e) {
        return null
    }
    if (undecided) {
        return null
    }
    return exec
}

//
// The start-up checks that need what the site maps to (PREFLIGHT's preflight.json) and the session's
// configuration: a claude_code role may not run in a container or under a non-local executor, and a
// key a role names must be a defined Nextflow secret. `labels` maps a process name to its labels,
// `config` is the session's config, `qualified` the prefix of fully qualified process names, and
// `defined` answers whether a secret exists. Returns the first refusal, or null.
//
def checkSite(preflight, labels, config, qualified, defined, env_executor) {
    def roles   = new groovy.json.JsonSlurper().parseText(preflight.text).roles
    def engines = [ 'docker', 'podman', 'singularity', 'apptainer', 'charliecloud', 'shifter', 'sarus' ]
    def claudeRefusal = roleProcesses().entrySet().findResult { entry ->
        def role = entry.key
        if (roles[role]?.kind != 'claude_code') {
            return null
        }
        def on = engines.find { x -> config[x]?.enabled?.toString() == 'true' }
        if (on) {
            return "role '${role}' maps to claude_code, which must run outside a container, but ${on} is enabled; a site that uses claude_code runs without a container engine"
        }
        return entry.value.findResult { path ->
            def proc = simpleName(path)
            def exec = executorOf([ moduleName(proc), proc, "${qualified}:${path}".toString() ].unique(), labels[proc] ?: [], config.process, env_executor, config.executor)
            if (exec == null) {
                return "role '${role}' maps to claude_code but the executor of ${proc} cannot be decided from the configuration (a selector this check cannot evaluate); claude_code runs only under the local executor"
            }
            if (exec != 'local') {
                def via = moduleName(proc) == proc ? '' : " (${proc} is the module ${moduleName(proc)} under another name: a withName selector that matches ${moduleName(proc)} sets it too)"
                return "role '${role}' maps to claude_code but its process ${proc} would run under the ${exec} executor; claude_code runs only under the local executor${via}"
            }
            return null
        }
    }
    if (claudeRefusal) {
        return claudeRefusal
    }
    return roles.entrySet().findResult { entry ->
        def key = entry.value.key_env
        // a claude_code role is given no secret, so a key it names is not looked up
        if (!key || entry.value.kind == 'claude_code') {
            return null
        }
        def found
        try {
            found = defined.call(key)
        } catch (Exception e) {
            return "role '${entry.key}' names key ${key}, but the Nextflow secrets store could not be read (${e.getClass().getName()})"
        }
        if (!found) {
            return "role '${entry.key}' names key ${key}, which is not a defined Nextflow secret; define it with: nextflow secrets set ${key} <value>"
        }
        return null
    }
}

//
// The triage screen's model server, as PREFLIGHT found it (preflight.json's screen_server_problem, null when it answers or the
// site names none to ask). A screen whose server is down fails request by request while the gene is packaged without it, so a new
// run is refused: [ error: <message> ]. A resume is only warned, [ warning: <message> ], since its screen may be done already.
// [:] when there is nothing to say, or when every gene starts at batch, after the screen.
//
def checkScreenServer(preflight, rows, resumed) {
    def problem = new groovy.json.JsonSlurper().parseText(preflight.text).screen_server_problem
    if (!problem || !rows.any { row -> row[0].start_at == 'search' }) {
        return [:]
    }
    def found = "the model server of role 'triage-screen' does not answer (${problem}) at the address its settings.base_url gives in the site file"
    if (resumed) {
        return [ warning: "${found}: if TRIAGE_SCREEN still has to run, stop this resume and start the server first, or its requests fail and the check decides without the screen" ]
    }
    return [ error: "${found}: start it, or wait until it has loaded its model, and run again. In a container, 127.0.0.1 is the container itself" ]
}

// The one-row samplesheet --gene stands for, read through the samplesheet's own schema: the gene, and its study types
// when --study_types is given (the column is left out otherwise, as a sheet without it would be).
def geneSheet(gene, study_types) {
    def cells = [ gene, study_types ].findAll { v -> v }.collect { v -> '"' + v.toString().replace('"', '""') + '"' }
    return (study_types ? 'gene,study_types' : 'gene') + '\n' + cells.join(',') + '\n'
}

// A samplesheet row's meta as every process gets it. study_types is set only when the row names some, so a gene without
// any keeps the meta it had before the column existed, and the column moves no cache key of its tasks.
def rowMeta(meta) {
    return [ gene: meta.gene, typed: meta.gene, start_at: meta.start_at ?: 'search' ] + (meta.study_types ? [ study_types: meta.study_types ] : [:])
}

//
// The warning for a run that packaged more than one gene, or null. Every package of a run records the same base
// for `curation/publications.yaml` and `curation/.id_registry.yaml`, and `chd-curator integrate` refuses a package
// when any file it was based on (those two, the gene's literature file) changed since the run started; integrating
// one package may change either of the first two, and integrate refuses a package when either changed (curator's
// package.py, _integrate, read at 3e9c7b9). MERGE
// also numbers every gene's findings from the one counter the run started with, so the genes of a run carry
// overlapping ids: the refusal is what keeps them apart.
//
def sharedBaseWarning(packaged) {
    if (!packaged || packaged.size() < 2) {
        return null
    }
    def genes = packaged.sort(false).join(', ')
    return "${packaged.size()} genes were packaged (${genes}) against one base. chd-curator integrate refuses a package when publications.yaml, .id_registry.yaml or the gene's literature file changed since its run started. Once integrating the first package has changed publications.yaml or .id_registry.yaml, integrate refuses the others: integrate one, then re-run each remaining gene from the updated atlas"
}

//
// The end-of-run warning for the failed genes of genesSummary's rows: each gene once, with each of its failed processes after
// it (a gene fails once per process in the failure log), or null when none failed.
//
def failedGenesWarning(rows, outdir) {
    def failed = rows.findAll { x -> x[1] == 'failed' }
    if (!failed) {
        return null
    }
    def names = failed.collect { x -> x[0] }.unique()
    return "genes failed: " + names.collect { gene ->
        "${gene} (" + failed.findAll { x -> x[0] == gene }.collect { x -> "${x[2]}, ${x[3]}" }.join('; ') + ")"
    }.join(', ') + " -- see ${outdir}/pipeline_info/genes.tsv"
}

//
// The run summary, one header row and then one row per samplesheet gene (per failed process for a gene that failed):
// gene, status (packaged | nothing to read | failed), process, kind (content | infrastructure), exit status, work folder. `failures` are
// the lines base.config's error strategy appended while the run went: gene, process, exit, kind, work folder, tab
// separated. A gene neither packaged nor named there was never finished (the run stopped, or was stopped, first): it
// is failed with no process and kind infrastructure, never left out or called packaged. A gene in `nothing` (BATCH found
// no paper to read) is `nothing to read`, process BATCH, with no kind: it was finished, and has no package.
// `packaged` is the genes whose PACKAGE has emitted. A packaged gene with failures recorded is listed with one `packaged` row per
// failed process, naming it. Two failures are survived: a shadowed TRIAGE_SCREEN's (exit 1 or 75, ignored: TRIAGE's join then
// lets the gene go on with no screen answers, and the check decides every hit), and a REPORT's, which comes after the package.
// Any other process's ignored failure ends its gene's channel there (a join, or a groupTuple with `remainder: false`, never
// completes), so such a gene is never packaged.
//
def genesSummary(genes, packaged, failures, nothing = []) {
    def logged = failures.findAll { x -> x.trim() }.collect { x -> x.split('\t', -1) as List }
    def rows   = [ [ 'gene', 'status', 'process', 'kind', 'exit', 'work_dir' ] ]
    genes.each { gene ->
        if (gene in packaged) {
            def kept = logged.findAll { x -> x[0] == gene }.unique { x -> x[1] }
            if (kept) {
                kept.each { f -> rows << [ gene, 'packaged', f[1], f[3], f[2], f[4] ] }
            } else {
                rows << [ gene, 'packaged', '-', '-', '-', '-' ]
            }
            return
        }
        if (gene in nothing) {
            rows << [ gene, 'nothing to read', 'BATCH', '-', '-', '-' ]
            return
        }
        def mine = logged.findAll { x -> x[0] == gene }.unique { x -> x[1] }
        if (mine) {
            mine.each { f -> rows << [ gene, 'failed', f[1], f[3], f[2], f[4] ] }
        } else {
            rows << [ gene, 'failed', '-', 'infrastructure', '-', '-' ]
        }
    }
    return rows
}
