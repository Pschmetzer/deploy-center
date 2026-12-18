# Ansible role `deploy_center_deploys`

Installs the `deploys` CLI on a build server: from the release tarball (checked against its
SHA-256) or with Homebrew, and makes the config folder with mode `0700`. It writes no token and
starts no build. Not run against a real host here; run it with `--check` first.

```
ansible-playbook -i inventory site.yml -e deploys_sha256=<line from checksums.txt>
```

Variables are in `roles/deploy_center_deploys/defaults/main.yml`. Pulumi users can run the same
steps from a `remote.Command`; the role is the reference.
