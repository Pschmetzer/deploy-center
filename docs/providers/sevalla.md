# Sevalla in Deploy Center

Sevalla Application Hosting (formerly Kinsta's application hosting). Deploy Center lists your applications with their repository, address and newest deployment, deploys by hand (also a given commit), cancels, rolls back and shows build logs.

It was written from Sevalla's own `@sevalla/cli` and is tested with stand-in answers. **Not yet tried against a real account**, so a status name or field may need a small fix on first use.

## What you need

An API key from Sevalla.

## Turn it on

```bash
deploys providers enable sevalla
```

```bash
pbpaste | deploys sevalla set-key
```

The key is tried first and saved in the keychain (`deploy-center-sevalla`). `SEVALLA_API_KEY` or `SEVALLA_API_TOKEN` in the environment wins. It goes to curl on stdin, never as an argument.

## Turn push-deploys off

Not from here: Sevalla's API has no field for **Automatic deployment**. Turn it off in the application's settings. The list shows the auto-deploy column as unknown.

## Deploy, cancel, roll back

`deploys deploy my-app` starts a deployment of the default branch, `--sha <commit>` (the full 40 characters) of that commit, `--no-cache` without the build cache. `deploys cancel` stops a running one, `deploys logs my-app` shows its build log. `deploys rollback my-app` lets Sevalla take the last successful deployment of another commit; a chosen deployment cannot be named.

## Undo

`deploys providers disable sevalla`, delete the key in Sevalla and `security delete-generic-password -a "$USER" -s deploy-center-sevalla`.
