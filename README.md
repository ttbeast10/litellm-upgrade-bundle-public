# Upgrade LiteLLM 1.91.3 to 1.108.35 on Kubernetes, on a copy of the database

LiteLLM 1.108.35 runs on a copy of the database without the request logs. First on staging, where an existing API key has to work, then on production. The scripts only read the original database, so the way back is one command.

```bash
git clone https://github.com/ttbeast10/litellm-upgrade-bundle-public.git
```

- **Guide:** [English](GUIDE.en.md) · [עברית](GUIDE.he.md)
- **Order:** `settings.sh`, `0-image.sh`, `1-check.sh`, `2-staging.sh`, `3-compare.sh`, `4-upgrade.sh`, `6-finish.sh`. The way back is `5-back.sh`.
- **Needs:** `bash` and `kubectl`, and `docker` for `0-image.sh`. Postgres has to run in a pod of the same cluster.
- **The image isn't here.** Part of the official image is under the LiteLLM Enterprise license, which doesn't allow redistribution. `0-image.sh get` downloads it from Docker Hub, pinned by digest.
- **Test log:** [test-log.en.txt](test-log.en.txt), with made-up data.

This is not an official LiteLLM project. Try it on staging first.

The folder `state/` is created on your machine and holds a copy of the Deployment, so don't commit it.
