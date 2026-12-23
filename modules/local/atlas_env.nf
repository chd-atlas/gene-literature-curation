include { sq } from './shell_quote'

//
// The shell lines a task needs to run curator against the atlas, for every process that passes --atlas-cli. A CHD_ATLAS_CLI
// already in the task's environment is kept: the curator images set one, as the checkout's .venv does not run in a container.
// The lines are joined with the script block's indent, which Nextflow strips from the whole script.
//
def atlasEnv(atlas) {
    return [
        "export PYTHONPATH=${sq(atlas + '/src')}",
        "export CHD_ATLAS_SRC=${sq(atlas + '/src')}",
        'ATLAS_CLI="${CHD_ATLAS_CLI:-}"',
        '[ -n "$ATLAS_CLI" ] || ATLAS_CLI=' + sq(atlas + '/.venv/bin/chd-atlas'),
    ].join('\n    ')
}
