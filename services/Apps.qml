pragma Singleton

import Quickshell

// Starts apps so they outlive the shell. Run as quickshell.service, everything the shell
// starts lands in the service's cgroup, and stopping or restarting it (switching themes, a
// rebuild) kills them all, games included. systemd-run --scope gives each its own scope under
// app.slice instead; without systemd-run they're started as before.
Singleton {
    id: root

    // Starts COMMAND (an argument list), in DIR if given.
    function start(command: var, dir: string): void {
        const cmd = ["sh", "-c", 'if command -v systemd-run >/dev/null; then exec systemd-run --user --scope --slice=app.slice --collect --quiet -- "$@"; fi; exec "$@"', "sh", ...command];
        Quickshell.execDetached(dir ? {
            command: cmd,
            workingDirectory: dir
        } : cmd);
    }

    // Starts a desktop entry, as DesktopEntry.execute() would.
    function run(entry: var): void {
        start(Array.from(entry.command), entry.workingDirectory ?? "");
    }
}
