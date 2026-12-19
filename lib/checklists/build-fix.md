# Build fix

- Reproduce the failure first: the same command, and the error the log shows.
- Fix the cause, not the symptom; never switch a check, a test or a lint rule off to get green.
- Run the full type check and the build afterwards, not only the file you changed.
- When a dependency is the cause: pin or update only that one, and say why in the pull request.
- Look for the same mistake elsewhere in the code and fix it there too.
- Write the cause and how you verified the fix in the pull request.
