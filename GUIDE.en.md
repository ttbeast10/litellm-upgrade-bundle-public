# Upgrade LiteLLM step by step

Dec 31, 2026

You copy the database without the logs, and LiteLLM 1.108.35 runs on the copy. First on staging, where you check that an existing API key works. Then on production. The old database is only read, so the way back is one command.

Every step below was run on Kubernetes 1.34 with the files from this repository, the official images and made-up data. The full log is in `test-log.en.txt`.

## Part 1: get the files

**Step 1. Clone the repository and get the image,** on a machine with internet and Docker:

```bash
git clone https://github.com/ttbeast10/litellm-upgrade-bundle-public.git
cd litellm-upgrade-bundle-public
bash 0-image.sh get litellm-database
```

Write the image that runs today: `litellm-database`, `litellm` or `litellm-non_root`. The script downloads the official 1.108.35 image from Docker Hub, pinned by its digest, into the folder `image`. It's between 400 and 650 MB, for linux/amd64.

If the image is already in your registry, or if the cluster pulls from Docker Hub by itself, skip the last line and step 3.

**Step 2. Fill in three lines.** On a machine with `kubectl` access to the cluster, open `settings.sh` and write the namespace, the name of the LiteLLM Deployment, and the name of the Postgres pod:

```bash
kubectl get deploy,pod -A | grep -iE "litellm|pg|postgres"
```

**Step 3. Push the image to your registry.** If the registry has no internet access, copy the whole folder to a machine that can reach it. Then write the full name you want:

```bash
bash 0-image.sh push <registry>/<project>/litellm-database:v1.108.35
```

Good: the line starts with `OK`. If this name isn't today's image name with the new tag, write it in `IMAGE=` in `settings.sh` too.

## Part 2: staging, and your API key

Production keeps working in this whole part.

**Step 4. Check.** This only reads.

```bash
bash 1-check.sh
```

`OK` lines need nothing. For a `LOOK` line:

| LOOK says | What to do |
| --- | --- |
| The master key is `sk-1234` or missing | Go on. The scripts let 1.108.35 start with it. Replace it at the end |
| A migration never finished | Go on. The scripts fix it in the copy |
| Redis is in use | Go on. Staging runs without it |
| `fallbacks` is written as text | Change it in `config.yaml` to a list, `[{"model-a": ["model-b"]}]` |
| The database address is inside `config.yaml` | Move it to the `DATABASE_URL` variable before step 7 |
| Argo CD or an HPA | Turn it off before step 7, and back on after step 9 |

**Step 5. Build staging.**

```bash
bash 2-staging.sh
```

It creates a new namespace, `litellm-staging`, with its own Postgres, a copy of production without the logs, and LiteLLM 1.108.35 with the same master key. Good: `LiteLLM is up`.

**Step 6. The same API key, on production and on staging.** Have ready a key that people use today, a model that you added in the UI and that the key may call, and the email and password of a regular user.

```bash
bash 3-compare.sh
```

It sends the same request with the same key to both, and one short "hi" to every model in the database. Good: `same` in every row, and at the end:

```text
Your key on production: 200
Your key on staging: 200
OK    the same API key works on staging
```

| Your key on staging | What it means |
| --- | --- |
| 400 `Invalid model name` | Staging can't open the models. Its master key isn't production's |
| 401 | The key was created after the copy. Run step 5 again |
| 500, or 0 | Staging can't reach the model's server |

To look at staging in the browser, run this, and open `http://localhost:4000/ui`:

```bash
kubectl -n litellm-staging port-forward svc/litellm 4000
```

**Staging now holds real keys.** Anyone who can read that namespace can use them, so delete it in step 10.

## Part 3: production

**Step 7. Upgrade.** LiteLLM is down during this step. Clients get 503 until it ends, and that is expected. In the test runs it took about half a minute.

```bash
bash 4-upgrade.sh
```

It runs the checks, and asks you to type `upgrade`. Then it goes down to 0 pods, copies again into a new database called `new`, starts one pod of 1.108.35 on it, and runs the same checks. Good: `RESULT: all 12 the same`. The number is different when you have more models.

**Step 8. Log in to the UI in the browser,** once as admin and once as a regular user, and look at your models and keys.

**Step 9. Put things back.**

```bash
bash 6-finish.sh
```

It puts back the probes and the usual number of pods. Then write in your chart or manifests the new tag, and the name `new` at the end of `DATABASE_URL`. If you don't, the next deploy goes back to the old database.

**Step 10. Delete staging.**

```bash
bash 2-staging.sh delete
```

## The way back

```bash
bash 5-back.sh
```

It brings back 1.91.3 on the old database, and runs the checks again. It works after step 7, and also after step 9. Keys and models that were created after the upgrade stay in the new database only.

Keep the old database for a few weeks. Deleting it is what frees the disk, and after that there is no way back.

## If it doesn't come up

The script prints the last lines of the log. On production, go back first, and then look:

| The log or the script says | What to do |
| --- | --- |
| `the cluster can't pull the image` | Check the name in your registry, and write it in `IMAGE=` in `settings.sh` |
| `P3009`, or `Migration completion could not be verified` | Run the same script again. It starts from a fresh copy |
| `the master key is a publicly known default` | You started it without the scripts. See step 4 |
| `must be a list of model names` | Fix `fallbacks`, as in step 4 |
| Anything else | Search for the line in the [LiteLLM issues](https://github.com/BerriAI/litellm/issues) |

## If the master key was `sk-1234`

Do this after step 9. `<new-key>` is a long random value that starts with `sk-`. Keep it somewhere safe.

```bash
kubectl -n <namespace> scale deploy/<litellm> --replicas=1
kubectl -n <namespace> set env deploy/<litellm> LITELLM_MASTER_KEY=<new-key> \
  LITELLM_MIGRATE_FROM_MASTER_KEY=sk-1234 \
  LITELLM_DANGEROUSLY_PERMIT_WEAK_OR_UNSET_MASTER_KEY-
```

LiteLLM encrypts the models again by itself. Users' keys don't change. When the models answer, take out `LITELLM_MIGRATE_FROM_MASTER_KEY`, go back to the usual number of pods, and write the new key in your Secret too.

## By hand, without the scripts

For when you can't bring the scripts in. These commands were run too.

**Copy production to a staging that you already have.** The master key on staging has to be production's.

```bash
kubectl -n <prod> exec <postgres-pod> -- pg_dump -U <user> -Ox \
  --exclude-table-data='*pend?og*' <db> > copy.sql
kubectl -n <staging> exec <postgres-pod> -- createdb -U <user> new
kubectl -n <staging> exec -i <postgres-pod> -- psql -q -U <user> new < copy.sql
rm copy.sql
```

Good: no line that says `ERROR`. Then set the tag `v1.108.35`, production's master key, and a `DATABASE_URL` that ends with `/new` on staging's LiteLLM. Take production's Redis out of its settings.

**Your API key test.** Run it once with production's address and once with staging's:

```bash
curl -s https://<litellm>/v1/chat/completions \
  -H "Authorization: Bearer <api-key>" -H "Content-Type: application/json" \
  -d '{"model":"<model>","messages":[{"role":"user","content":"hi"}]}'
```

**Production.** The first command shows the number of the current revision. Write it down for the way back.

```bash
kubectl -n <prod> rollout history deploy/<litellm>
kubectl -n <prod> scale deploy/<litellm> --replicas=0
kubectl -n <prod> exec -it <postgres-pod> -- sh
```

Wait until no LiteLLM pod is left. Then, in the Postgres pod:

```bash
export PGUSER=<user>
createdb new
pg_dump -Ox --exclude-table-data='*pend?og*' <db> | psql -q new
exit
```

And back outside:

```bash
kubectl -n <prod> set image deploy/<litellm> <container>=<image>:v1.108.35
kubectl -n <prod> set env deploy/<litellm> DATABASE_URL='postgresql://<user>:<password>@<host>:5432/new'
kubectl -n <prod> scale deploy/<litellm> --replicas=1
```

**Back, by hand:**

```bash
kubectl -n <prod> scale deploy/<litellm> --replicas=0
kubectl -n <prod> rollout undo deploy/<litellm> --to-revision=<number>
kubectl -n <prod> scale deploy/<litellm> --replicas=1
```

## What was tested, and what wasn't

- **The normal case:** a random master key, Postgres 16, 300,000 log rows, a team, a regular user, 8 keys and 3 models from the UI. Staging, upgrade, way back, and upgrade again: 12 checks out of 12 the same each time.
- **A harder case:** `sk-1234`, Redis, an unfinished migration, 2 pods, Postgres 14 in another namespace, and a database user that can't create databases. Everything passed, and so did the way back and the replacement of `sk-1234`.
- **A wrong master key on staging:** both logins still worked, but step 6 failed with 400, as it should.
- **Changes that come with 1.108.35:** managing organizations asks for a LiteLLM Enterprise license, and a key over its budget gets 422 instead of 429.
- **Not tested:** network storage such as NFS, a very large database, real models, Argo CD, SSO, and a Postgres image that isn't the official one.
