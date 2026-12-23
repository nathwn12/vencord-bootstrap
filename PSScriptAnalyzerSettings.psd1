# PSScriptAnalyzerSettings.psd1 - CI lint settings only, never a runtime dep.
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Deliberate Write-Host lines: the default text output is the product.
        'PSAvoidUsingWriteHost',
        # Plural helper names read better at call sites.
        'PSUseSingularNouns',
        # Internal launch helper; callers gate side effects.
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
