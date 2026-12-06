# eks-terraform-pipeline

Public portfolio repo: a Spring Boot service on EKS, with the AWS side in Terraform and CI/CD in
GitHub Actions. Interviewers read every file, so every line has to be one Devin can explain. The
README's "Design choices" section is the record of why things are the way they are. Keep it in step
with the code.

## Hard rules

- **Never change anything in AWS.** No `terraform apply`, `destroy`, `import`, or `state` commands,
  no `aws` CLI calls that write, and no `kubectl` or `helm` against a real cluster. Devin runs those
  himself. `terraform fmt`, `init -backend=false`, `validate`, and `tflint` are fine.
- **The cluster stack bills by the hour**, about $0.24 (README, "Cost"). Before adding any billable
  resource, say what it costs per hour. Anything Kubernetes creates in AWS on its own (load balancers,
  EBS volumes from PVCs) also breaks `terraform destroy`. See "Why no load balancer".
- **Never push, create the GitHub repo, or change GitHub settings without Devin's explicit OK.**
  Pin the target in every command handed over: `git -C <absolute repo path> push`,
  `gh ... --repo dpulley/eks-terraform-pipeline`. Never `--source=.` or a bare `git push`.
- Ask before every commit. The author is set in this repo's local git config
  (`dpulley@users.noreply.github.com`). Leave it.
- README and commit messages go out under Devin's name. Use the `devin-voice` skill for them.

## Layout

- `infra/bootstrap/`: applied once, local state (gitignored). State bucket, GitHub OIDC provider,
  plan/push/deploy roles, ECR, budget.
- `infra/cluster/`: apply-test-destroy. S3 backend, bucket passed at init time.
- `app/`: Spring Boot 4.2, Java 21, Maven. Distroless runtime image, base images pinned by digest.
- `k8s/namespace.yaml`: admin-applied. `k8s/hello/`: Helm chart, deployed by CI.
- `.github/workflows/`: `ci.yml` (every PR and push to main), `deploy.yml` (manual).

## Names that must agree

Changing one of these means changing all of its places:

| Value | Where |
|---|---|
| Project name `eks-terraform-pipeline` | `project` variable in both stacks, `PROJECT` and `ECR_REPOSITORY` in the workflows |
| Namespace and service account `hello` | `app_namespace` and `app_service_account` in `infra/cluster`, `k8s/namespace.yaml`, chart values, `deploy.yml` |
| Kubernetes version | `kubernetes_version` in `infra/cluster/variables.tf`, `KUBERNETES_VERSION` in `ci.yml` |
| Terraform, tflint, Helm versions | `ci.yml` and `deploy.yml` env blocks |
| Java 21 | `app/pom.xml`, both `FROM` lines in `app/Dockerfile`, `setup-java` in `ci.yml` |
| Shutdown timing (5s preStop, 20s Spring, 30s grace) | `k8s/hello/values.yaml`, `app/src/main/resources/application.yaml` |

Actions are pinned by full commit SHA with the tag in a comment. Resolve a new tag with
`gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`. Never pin to a tag alone.

## Checks to run after any change

All from the repo root, with each tool on PATH. A shell opened before a winget install does not see
the new tool until PATH is refreshed.

```
terraform fmt -check -recursive infra
terraform -chdir=infra/bootstrap init -backend=false
terraform -chdir=infra/bootstrap validate
terraform -chdir=infra/cluster init -backend=false
terraform -chdir=infra/cluster validate
tflint --init
tflint --recursive --config "<absolute repo path>/.tflint.hcl"
mvn -B -f app/pom.xml verify
helm lint k8s/hello --strict --values k8s/hello/ci/test-values.yaml
helm template hello k8s/hello --namespace hello --values k8s/hello/ci/test-values.yaml --output-dir rendered
kubeconform -strict -summary -kubernetes-version 1.37.0 rendered k8s/namespace.yaml
actionlint
```

Not checkable locally: the Docker build and hadolint (no Docker on this machine), and anything that
needs AWS. CI covers the first two. The rest is only proven by Devin's apply-test-destroy run.
