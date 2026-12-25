# GitHub Actions Push and Deploy Setup

The setup that CI must have to push Docker images to ECR and to deploy them to ECS. For the deploy and rollback steps, see [OPS.md](../OPS.md).

```
pull_request   --> docker-build        build only, no AWS credentials
run on master  --> docker-build-push --> deploy-production
                   ecr-main              production (waits for approval)
```

A writer can change the workflow file on a branch. So the protection rules of the GitHub environments are the gate, not the workflow file.

## Environments

Create an environment in Settings > Environments **before** a workflow uses it. If it does not exist, GitHub creates it with no protection rules.

| Environment | Branch rule | Required reviewers | AWS role |
|---|---|---|---|
| `ecr-main` | `master` only | None | `GitHubActions-ECR-Push-pybot` |
| `production` | `master` only | `irvingpop` or `kylemh`: one approval, self-approval allowed, no admin bypass | `GitHubActions-Deploy-pybot-production` |

`ecr-main` does not wait, because the org ruleset on `master` requires a pull request with code-owner review.

## AWS roles

Terraform in [operationcode_infra](https://github.com/OperationCode/operationcode_infra) defines the roles, their trust, and their permissions: [`github_actions_ecr.tf`](https://github.com/OperationCode/operationcode_infra/blob/main/terraform/github_actions_ecr.tf) (push) and [`github_actions_deploy.tf`](https://github.com/OperationCode/operationcode_infra/blob/main/terraform/github_actions_deploy.tf) (deploy). Do not edit them by hand.

ECR cannot limit a role to one tag, so the deploy role can write any tag in the repository.

## Secret

`AWS_ROLE_ARN` (repository secret) is the ARN of the push role. The ARN of the deploy role is in `ci.yml`.

```bash
gh secret set AWS_ROLE_ARN --repo OperationCode/operationcode-pybot --body "arn:aws:iam::633607774026:role/GitHubActions-ECR-Push-pybot"
```
