# vencord-bootstrap

One product: `vencord-setup.ps1`. Patching is not reimplemented here; the script drives upstream's released engine.

- Keep the script pure ASCII with no BOM.
- Verify with: `powershell -NoProfile -ExecutionPolicy Bypass -File vencord-setup.ps1 -DryRun`
- No releases or tags of our own. Do not re-add release workflows.
- License: see `LICENSE` (upstream GPL-3.0).
