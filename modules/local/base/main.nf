process BASE {
    tag "${meta.gene}"
    label 'process_single'
    // A resume always re-hashes: the atlas is read by value, so Nextflow cannot see it change.
    cache false

    container "${params.curator_container}"

    input:
    val meta
    val atlas        // the absolute atlas path, never staged
    val atlas_head   // the atlas HEAD read on the launch host, or null

    output:
    tuple val(meta), path('base.json'), emit: base

    script:
    def sq = { v -> "'" + v.toString().replace("'", "'\\''") + "'" }   // shell-quotes a value that came from the user
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}

    CURATOR="\$(command -v chd-curator)"
    SHEBANG="\$(head -n 1 "\$CURATOR" | sed 's/^#!//')"
    set -- \$SHEBANG
    case "\$1" in */env) PY="\$2" ;; *) PY="\$1" ;; esac

    # curator's refusals (an interrupted integrate's leftovers, an unreadable atlas) are printed on stdout with exit 2: keep
    # the output in a file and show it on stderr with curator's own exit status, so the task's error output names the
    # refusal and exit 2 still stops the run. (Piped into the python below, the message would be eaten by the JSON
    # parser and the pipeline's pipefail would turn the status into the parser's 1, a content failure.)
    rc=0
    chd-curator base --atlas ${sq(atlas)} --gene '${meta.gene}' > base.raw.json || rc=\$?
    if [ "\$rc" -ne 0 ]; then
        cat base.raw.json >&2
        exit "\$rc"
    fi

    # The curator image has no git, so base prints a null commit inside it: fill that one from
    # the launch host's reading, and never replace a commit base did print.
    "\$PY" -c '
import json, sys
base = json.load(sys.stdin)
head = sys.argv[1]
if base.get("atlas_commit") is None and head:
    base["atlas_commit"] = head
sys.stdout.write(json.dumps(base, indent=2, sort_keys=True) + "\\n")
' '${atlas_head}' < base.raw.json > base.json
    """
}
