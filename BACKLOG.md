# Deferred improvements

These items are intentionally outside the current safe-rewrite scope. They
must not weaken the default preview-and-approve workflow.

## P2

### Add an opt-in, versioned extension manifest for verified tool locations

Keep the built-in candidate list intentionally small. Add a documented local
manifest format that lets advanced users declare additional executable-parent
directories, validation rules, and target scope. Require an explicit opt-in
parameter before reading it, show every manifest-derived candidate in the
preview, and never recursively scan arbitrary directories.

## P3

### Produce a redacted, machine-readable operation report

Offer an optional JSON report containing the selected scopes, proposed and
applied changes, backup location, and write outcome.
Avoid recording unrelated environment variables or secrets. This would make
support investigations reproducible without relying on console scrollback.

### Add Windows CI coverage across supported PowerShell versions

Run the test suite on a Windows hosted runner for Windows PowerShell 5.1 and
PowerShell 7. Include a non-elevated Machine-scope preflight case and protect
tests from changing the runner's real persistent `PATH` values.

### Make the administrator launcher resilient to unusual repository paths

Replace the string-built PowerShell command in the batch launcher with an
argument-passing approach verified for paths containing spaces, ampersands,
and apostrophes. Keep the launcher preview-only and preserve the visible UAC
prompt.
