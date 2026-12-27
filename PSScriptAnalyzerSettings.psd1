@{
    Severity     = @('Error', 'Warning')
    # Hooks fail open on purpose: a hook problem must never stop the host, so some catch blocks are empty.
    ExcludeRules = @('PSAvoidUsingEmptyCatchBlock')
}
