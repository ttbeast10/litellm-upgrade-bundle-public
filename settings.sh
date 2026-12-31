# Fill in the first three lines. The rest can stay as it is.
NS=litellm              # namespace of the LiteLLM that runs today
APP=litellm             # name of its Deployment      (kubectl -n <namespace> get deploy)
PG=postgres-0           # name of the Postgres pod    (kubectl -n <namespace> get pod)

PG_NS=$NS               # namespace of the Postgres pod, if it is a different one
STAGING_NS=litellm-staging   # a namespace that does not exist yet
IMAGE=                  # full name of the 1.108.35 image in your registry. Empty = today's image name with the new tag
