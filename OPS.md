# Pybot Operations Runbook

How pybot is built, deployed, rolled back, and debugged.

## 1. Overview

```
 PR  ---> CI: build only (no push)
 merge to master
   ---> Build and Push Docker Image   pybot:sha-<commit>-<run id>-<attempt>, no other tag
   ---> Deploy to Production          waits for approval   :prod    --> pybot_prod
```

| Service | Image tag | Hostname | Health URL |
|---|---|---|---|
| `pybot_prod` | `pybot:prod` | `pybot.operationcode.org` | none |

- Cluster: `operationcode-ecs-us-east-2`. Region: `us-east-2`. The service runs one task.
- The task definition pins a tag, not a digest. ECS reads the tag at the start of a deployment and keeps that digest. A later restart of the task does not read the tag again.
- The service is defined in [operationcode_infra](https://github.com/OperationCode/operationcode_infra) (`terraform/apps.tf`, `terraform/pybot/`). Change settings there, not by hand. Terraform is not part of a release.

## 2. How images are built

- A pull request builds and smoke tests the image. It pushes nothing.
- The image is a trimmed Amazon Linux 2023: only the packages the app needs, with no package manager. Add a new system library to the `rootfs` stage in the [Dockerfile](Dockerfile).
- A merge to `master` pushes `pybot:sha-<commit>-<run id>-<attempt>`. The build job does not move `:prod`; the deploy job does.
- To rebuild without a code change: Actions > CI > "Run workflow" on `master`. The run then deploys as after a merge. Runs on other branches push nothing.
- Security setup (environments, IAM roles, trust policies): [`.github/SETUP.md`](.github/SETUP.md).

## 3. Deploy

A merge to `master` builds the image. Production waits for an approval. ECS starts the new task before it stops the old one, so a deployment causes no outage. There is no staging, so production is the first run of an image.

1. Open the newest run on `master` in Actions > CI. Reject older runs that wait for approval.
2. Check that `Build and Push Docker Image` is green.
3. Select "Review deployments", then approve `production`.
4. When `Deploy to Production` is green, check that the bot answers in Slack. Then check the [logs](#7-logs-and-troubleshooting).

**If a deploy job is red:** when ECS cannot start the new image, it goes back to the old one, but the tag stays on the bad image. Deploy a good image ([section 4](#4-roll-back)). Do not force a new deployment by hand before that: it starts the bad image.

## 4. Roll back

Revert the pull request and merge: the revert goes to production after the approval. If that is too slow, use the break-glass commands. Do not re-run production jobs of an old run.

An image from before the Amazon Linux 2023 change has no `curl`, so its health check fails after ECS uses `curl`.

### Break-glass: deploy by hand

This goes around the approval, so get the OK of a maintainer first. The block ends with an error if ECS does not deploy the image.

```bash
IMAGE="sha-COMMIT-RUNID-ATTEMPT"   # copy it from the job summary of a good deployment
(
  set -euo pipefail
  export AWS_PROFILE=operationcode AWS_REGION=us-east-2
  C=operationcode-ecs-us-east-2 S=pybot_prod
  WANT=$(aws ecr batch-get-image --repository-name pybot --image-ids imageTag="$IMAGE" --query 'images[0].imageId.imageDigest' --output text)
  HAVE=$(aws ecr batch-get-image --repository-name pybot --image-ids imageTag=prod --query 'images[0].imageId.imageDigest' --output text)
  if [ "$HAVE" != "$WANT" ]; then   # put-image fails if the tag is already on this digest
    M=$(aws ecr batch-get-image --repository-name pybot --image-ids imageTag="$IMAGE" --query 'images[0].imageManifest' --output text)
    aws ecr put-image --repository-name pybot --image-tag prod --image-digest "$WANT" --image-manifest "$M" --query 'image.imageId'
  fi
  ID=$(aws ecs update-service --cluster "$C" --service "$S" --force-new-deployment --query "service.deployments[?status=='PRIMARY'].id" --output text)
  while sleep 15; do
    STATE=$(aws ecs describe-services --cluster "$C" --services "$S" --query "services[0].deployments[?id=='$ID'].rolloutState" --output text)
    echo "deployment $ID: $STATE"
    case "$STATE" in COMPLETED) exit 0 ;; FAILED | "") echo "STOP: ECS did not deploy the image"; exit 1 ;; esac
  done
)
```

## 5. Open a shell (ECS Exec)

ECS Exec is enabled on `pybot_prod`. You need the `session-manager-plugin` (`brew install --cask session-manager-plugin`).

```bash
export AWS_PROFILE=operationcode AWS_REGION=us-east-2
C=operationcode-ecs-us-east-2
S=pybot_prod
T=$(aws ecs list-tasks --cluster $C --service-name $S --query 'taskArns[0]' --output text)
aws ecs execute-command --cluster $C --task "$T" --container $S --interactive --command "/bin/sh"
```

The working directory is `/app`. Type `exit` to leave. An ECS Exec session runs as root.

**Warning:** this is a shell inside the live production container, and the secrets are in its environment. Do not print them. Prefer read-only commands. Do not change data unless you have a reviewed plan. CloudWatch receives the session output, and CloudTrail records the API call.

## 6. Dependency updates

Policy (see [`.github/dependabot.yml`](.github/dependabot.yml)):

- Dependabot runs each Monday. Python and GitHub Actions: one grouped minor/patch pull request each. Docker: the base image is a dated Amazon Linux 2023 tag and digest. OS and Python fixes arrive only as a new tag.
- Dependabot ignores major versions. A security fix that needs a major shows only as a Dependabot alert. Apply it by hand.
- The cooldown for Python, GitHub Actions and Docker is 3 days. It matches the 72-hour supply-chain rule of the org PR reviewer: do not take a release that is less than 72 hours old. For Docker, Dependabot can skip this check, so check the tag age in the pull request.
- Never apply a major version, unless a security fix requires it.

To update by hand:

1. Update within the constraints of `pyproject.toml`:
   ```bash
   poetry update
   ```
2. Check the release date of each changed package. Put back any version that is less than 72 hours old (`poetry add "<package>@<previous version>"`, or edit `poetry.lock` back with `git checkout -p poetry.lock`).
3. Run the same checks as CI (the Makefile has them):
   ```bash
   make ci      # ruff check, ruff format --check, pytest with coverage, bandit
   ```
4. Open one pull request with the `pyproject.toml` and `poetry.lock` changes. After the merge, deploy as in section 3.

## 7. Logs and troubleshooting

All containers write to one CloudWatch log group, `ecs-20221213004720404200000001`. The stream prefix is `pybot_prod`.

```bash
export AWS_PROFILE=operationcode AWS_REGION=us-east-2
# Follow the logs
aws logs tail ecs-20221213004720404200000001 --log-stream-name-prefix pybot_prod --follow
# Check that the group name is still correct
aws logs describe-log-groups --log-group-name-prefix ecs-
```

Service state and deployments. `rolloutState` must be `COMPLETED`, and `runningCount` must equal `desiredCount`:

```bash
export AWS_PROFILE=operationcode AWS_REGION=us-east-2
C=operationcode-ecs-us-east-2
aws ecs describe-services --cluster $C --services pybot_prod \
  --query 'services[0].[runningCount,desiredCount,deployments[].[status,rolloutState,taskDefinition],events[:5].message]'
# If a new task keeps stopping: the stop reason of a stopped task
T=$(aws ecs list-tasks --cluster $C --service-name pybot_prod --desired-status STOPPED --query 'taskArns[0]' --output text)
aws ecs describe-tasks --cluster $C --tasks "$T" --query 'tasks[0].[stoppedReason,containers[0].reason]'
```

Target group health (one target per group, health path `/health`). The container health check calls the same path:

```bash
(
  set -euo pipefail
  export AWS_PROFILE=operationcode AWS_REGION=us-east-2
  TG=$(aws elbv2 describe-target-groups --names ecs-pybot-prod --query 'TargetGroups[0].TargetGroupArn' --output text)
  aws elbv2 describe-target-health --target-group-arn "$TG"
)
```

Errors and traces are in Sentry. Configure it with `SENTRY_DSN`, `SENTRY_TRACES_SAMPLE_RATE`, and `SENTRY_PROFILES_SAMPLE_RATE`.

## 8. Secrets

Secrets are in AWS Secrets Manager, in the JSON secret `prod/pybot` (us-east-2). Terraform turns every key of that secret into a task definition secret with the upper-case key as its name. ECS reads the values when a task starts. See `terraform/pybot/main.tf`.

- List the names, never the values:
  ```bash
  export AWS_PROFILE=operationcode AWS_REGION=us-east-2
  aws ecs describe-task-definition --task-definition pybot_prod --query 'taskDefinition.containerDefinitions[0].secrets[].name' --output text
  ```
- To change a value, edit the secret in Secrets Manager, then force a new deployment (below). A new key also needs a Terraform apply, because Terraform builds the list of secrets.
- Many values are tokens of other services (Slack, Airtable, and others). Issue the new token at that service first. This runbook has no rotation procedure for them.

If the last deploy job was red, deploy a good image first ([section 4](#4-roll-back)): this starts a new deployment.

```bash
(
  set -euo pipefail
  export AWS_PROFILE=operationcode AWS_REGION=us-east-2
  C=operationcode-ecs-us-east-2
  aws ecs update-service --cluster $C --service pybot_prod --force-new-deployment
  aws ecs wait services-stable --cluster $C --services pybot_prod
)
```

Then check that the bot answers in Slack, and check the logs.
