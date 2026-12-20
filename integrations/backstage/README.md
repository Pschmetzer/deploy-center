# Backstage card

[Deutsch](README.de.md)

A card for the Backstage catalog: what is waiting, when the project was last live, and a risk level. It reads the
`status.json` that [the status page](../statuspage/README.md) writes. It reads only; it never deploys.

An entity names its project:

```yaml
metadata:
  name: web
  annotations:
    deploycenter.app/project: web
    deploycenter.app/status-url: https://status.example.com/status.json   # optional
```

| File | What it is |
|---|---|
| `status.mjs` | Pure functions: `projectOf(entity)` and `summarize(status, name)`. No Backstage import. |
| `status.test.mjs` | Tests: `node integrations/backstage/status.test.mjs` |
| `DeployCenterCard.example.jsx` | The card for your Backstage app. Copy it; it is not built or tested here. |

## Risk

`status.json` has no risk field, so the card works it out from what is there:

- **high**: the live deploy failed, or the site check is down.
- **medium**: last deploy failed but the one before is live, a build is running, the site is slow, maintenance, 5 or more changes waiting, or waiting changes while the live deploy is older than 30 days.
- **low**: none of the above. **unknown**: never deployed, or the state is unknown.

An unknown `schema` or a project that is not in the file is said on the card, not guessed.
