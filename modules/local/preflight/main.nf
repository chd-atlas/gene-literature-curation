include { sq } from '../shell_quote'

process PREFLIGHT {
    label 'process_single'
    // A refusal (exit 2) stops the whole run: nothing else may start on a gene the atlas does not know.
    errorStrategy 'terminate'
    // A resume asks the atlas (is the gene resolved and published?) and the register (is the screen's model qualified?)
    // again: both are read by path, so Nextflow cannot see them change, as with BASE.
    cache false

    conda "${moduleDir}/../../../assets/curator-environment.yml"
    container "${params.curator_container}"

    input:
    val atlas           // the absolute atlas path, never staged
    path site_config
    val genes           // the genes as typed in the samplesheet
    val triage_shadow   // 'auto' or 'always'

    output:
    path 'preflight.json', emit: json
    path 'curator_version.txt', emit: curator_version   // which chd-curator ran; the workflow writes it to pipeline_info/ once the start-up checks pass

    script:
    def typed = genes.collect { x -> "'${x}'" }.join(' ')
    """
    export PYTHONPATH=${sq(atlas + '/src')}
    export CHD_ATLAS_SRC=${sq(atlas + '/src')}
    ATLAS_CLI="\${CHD_ATLAS_CLI:-}"
    [ -n "\$ATLAS_CLI" ] || ATLAS_CLI=${sq(atlas + '/.venv/bin/chd-atlas')}

    # The interpreter of the environment chd-curator lives in, so the site is read by curator's own loader.
    CURATOR="\$(command -v chd-curator)"
    PY="\$(curator-python "\$CURATOR")" || { echo "chd-curator at \$CURATOR: no python interpreter was found for it" >&2; exit 2; }

    "\$PY" -c "import importlib.metadata as m; print('chd-curator', m.version('chd-curator'))" > curator_version.txt

    : > genes.tsv
    i=0
    for g in ${typed}; do
        i=\$((i + 1))
        if ! "\$ATLAS_CLI" literature target "\$g" --root ${sq(atlas)} > "target.\$i.json" 2> "target.\$i.err"; then
            echo "gene \$g: \$(cat "target.\$i.json" "target.\$i.err")" >&2
            exit 2
        fi
        # search refuses a gene outside the publication gate (its literature would reach no page).
        if ! "\$PY" -c 'import json, sys; sys.exit(0 if json.load(open(sys.argv[1]))["published"] is True else 1)' "target.\$i.json"; then
            echo "gene \$g: not published in the atlas" >&2
            exit 2
        fi
        printf '%s\\t%s\\n' "\$g" "target.\$i.json" >> genes.tsv
    done

    SHADOW=false
    if [ '${triage_shadow}' = always ]; then
        SHADOW=true
        chd-curator check-site --site ${sq(site_config)} --shadow-role triage-screen >&2 || exit 2
    elif ! chd-curator check-site --site ${sq(site_config)} >&2; then
        chd-curator check-site --site ${sq(site_config)} --shadow-role triage-screen >&2 || exit 2
        SHADOW=true
    fi

    # A role whose backend is the Claude Code executable needs it to run: a `claude` that is missing, hangs or exits
    # non-zero is refused here, not found by the first batch. A site with no such role needs no claude.
    NEEDS_CLAUDE="\$("\$PY" -c 'import sys; from pathlib import Path; from chd_curator.site import load_site; print(any(b.kind == "claude_code" for b in load_site(Path(sys.argv[1])).roles.values()))' ${sq(site_config)})" || exit 2
    if [ "\$NEEDS_CLAUDE" = True ] && ! timeout 30 claude --version >/dev/null 2>&1; then
        echo "claude does not run: install Claude Code and log in, or map no role to claude_code" >&2
        exit 2
    fi

    "\$PY" - "\$SHADOW" ${sq(site_config)} <<'PYEOF'
    import json, sys
    from pathlib import Path
    from chd_curator.site import load_site

    genes = {}
    for line in Path("genes.tsv").read_text().splitlines():
        typed, target = line.split("\\t")
        genes[typed] = json.loads(Path(target).read_text())["symbol"]
    site = load_site(Path(sys.argv[2]))
    roles = {
        name: {"kind": b.kind, "model": b.model, "key_env": b.key_env}
        for name, b in sorted(site.roles.items())
    }
    # Only two secret names are supported (docs/usage.md, Keys); a role naming any other is refused here,
    # before a secret is looked up, so a misspelt name is not reported as "secret not defined".
    allowed = ("ANTHROPIC_API_KEY", "LLM_KEY")
    for name, role in roles.items():
        if role["key_env"] is not None and role["key_env"] not in allowed:
            print(f"role {name}: key_env '{role['key_env']}' is not one of {', '.join(allowed)}", file=sys.stderr)
            sys.exit(2)
    out = {"genes": genes, "shadow": sys.argv[1] == "true", "roles": roles}
    Path("preflight.json").write_text(json.dumps(out, indent=2, sort_keys=True) + "\\n")
    PYEOF
    """
}
