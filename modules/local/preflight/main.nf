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

    # The screen must be reachable on the route the run takes: route `ask` posts to the entry's own server, and every
    # openai_compat entry curator's register offers is a local llama.cpp model with no base_url, so a site written by
    # `site-init` stops at TRIAGE_SCREEN after the search unless the screen runs as a cluster job. Refused here, naming the fixes.
    # An address that nothing answers at is only recorded (preflight.json): the workflow decides, knowing whether a gene needs the
    # screen and whether the run is a resume. Asked from here because this task runs where the screen's will.
    SCREEN_PROBLEM=
    if [ '${params.screen_route}' = ask ]; then
        SCREEN_URL="\$("\$PY" -c 'import sys; from pathlib import Path; from chd_curator.site import load_site; b = load_site(Path(sys.argv[1])).roles.get("triage-screen"); print((b.settings.get("base_url") or "") if b is not None and b.kind == "openai_compat" else "no server")' ${sq(site_config)})" || exit 2
        if [ -z "\$SCREEN_URL" ]; then
            echo "role triage-screen is an openai_compat entry with no base_url, and --screen_route is ask: nothing answers it, so the run would stop at TRIAGE_SCREEN after the search. Fix one of: add a cluster: section to the site file (the screen then runs as a cluster job) or pass --screen_route cluster; or give the role settings.base_url, the address of a server that is running" >&2
            exit 2
        fi
        if [ "\$SCREEN_URL" != 'no server' ]; then
            SCREEN_PROBLEM="\$("\$PY" "\$(command -v server-answers)" "\$SCREEN_URL")" || exit 2
        fi
    fi

    # A role whose backend is the Claude Code executable needs it to run: a `claude` that is missing, hangs or exits
    # non-zero is refused here, not found by the first batch. A site with no such role needs no claude. Not checked where
    # claude_code cannot run anyway (this task in a container, or on a scheduler): the start-up check refuses the role
    # by name there, and this task's `claude` would be the container's or a node's, not the machine's the person logged in to.
    CHECK_CLAUDE=${!workflow.containerEngine && (task.executor ?: 'local') == 'local' ? 'true' : 'false'}
    NEEDS_CLAUDE="\$("\$PY" -c 'import sys; from pathlib import Path; from chd_curator.site import load_site; print(any(b.kind == "claude_code" for b in load_site(Path(sys.argv[1])).roles.values()))' ${sq(site_config)})" || exit 2
    if [ "\$NEEDS_CLAUDE" = True ] && [ "\$CHECK_CLAUDE" = true ]; then
        command -v timeout > /dev/null 2>&1 || { echo "the claude check needs the timeout command (GNU coreutils), which is not on PATH: install it (on macOS, brew install coreutils and put its gnubin folder on PATH), or map no role to claude_code" >&2; exit 2; }
        if ! CLAUDE_OUT="\$(timeout 30 claude --version 2>&1)"; then
            echo "claude does not run (its last line: \$(printf '%s\\n' "\$CLAUDE_OUT" | tail -n 1)): install Claude Code and log in, or map no role to claude_code" >&2
            exit 2
        fi
    fi

    "\$PY" - "\$SHADOW" ${sq(site_config)} "\$SCREEN_PROBLEM" <<'PYEOF'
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
    out = {"genes": genes, "shadow": sys.argv[1] == "true", "roles": roles, "screen_server_problem": sys.argv[3] or None}
    Path("preflight.json").write_text(json.dumps(out, indent=2, sort_keys=True) + "\\n")
    PYEOF
    """
}
