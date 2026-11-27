process BASE {
    tag "${meta.gene}"
    label 'process_single'
    // A resume always re-hashes: the atlas is read by value, so Nextflow cannot see it change.
    cache false

    container 'ghcr.io/chd-atlas/curator@sha256:025ced7b7c8895c282bd7959fe3f4eb88ec4fe14f01456b8775a773581e74209'

    input:
    val meta
    val atlas        // the absolute atlas path, never staged
    val atlas_head   // the atlas HEAD read on the launch host, or null

    output:
    tuple val(meta), path('base.json'), emit: base

    script:
    """
    export PYTHONPATH='${atlas}/src'
    export CHD_ATLAS_SRC='${atlas}/src'

    CURATOR="\$(command -v chd-curator)"
    SHEBANG="\$(head -n 1 "\$CURATOR" | sed 's/^#!//')"
    set -- \$SHEBANG
    case "\$1" in */env) PY="\$2" ;; *) PY="\$1" ;; esac

    # The curator image has no git, so base prints a null commit inside it: fill that one from
    # the launch host's reading, and never replace a commit base did print.
    chd-curator base --atlas '${atlas}' --gene '${meta.gene}' | "\$PY" -c '
import json, sys
base = json.load(sys.stdin)
head = sys.argv[1]
if base.get("atlas_commit") is None and head:
    base["atlas_commit"] = head
sys.stdout.write(json.dumps(base, indent=2, sort_keys=True) + "\\n")
' '${atlas_head}' > base.json
    """
}
