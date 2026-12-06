# eks-terraform-pipeline

A small Spring Boot service running on Amazon EKS. Terraform builds the AWS side. GitHub Actions
tests the service, builds the image, and deploys it with Helm. Nothing in GitHub holds an AWS key:
every job gets short-lived credentials through OIDC.

My production container work has been on ECS and Fargate. This repo is the same kind of service on
EKS. It is built to stand up, test, and tear down in about an hour, and one full run costs about 25
cents.

## Architecture

```mermaid
flowchart LR
  subgraph gh["GitHub Actions"]
    ci["ci workflow"]
    deploy["deploy workflow"]
  end

  subgraph aws["AWS account, us-east-1"]
    subgraph boot["infra/bootstrap: applied once, near free"]
      roles["CI roles: plan, push, deploy"]
      s3[("S3 state bucket")]
      ecr[("ECR repository")]
    end
    subgraph cluster["infra/cluster: apply, test, destroy"]
      eks["EKS control plane"]
      subgraph vpc["VPC, 2 availability zones"]
        nodes["Managed node group<br/>2 x t3.medium, private subnets"]
        nat["NAT gateway"]
      end
      ssm[("SSM parameter")]
    end
  end

  ci -- "OIDC" --> roles
  deploy -- "OIDC" --> roles
  ci -- "plan reads state" --> s3
  ci -- "push image" --> ecr
  deploy -- "helm upgrade" --> eks
  eks --- nodes
  nodes -- "pull image" --> ecr
  nodes -- "outbound" --> nat
  nodes -. "pod reads greeting with IRSA" .-> ssm
```

There are two Terraform stacks because there are two lifetimes.

- `infra/bootstrap` is applied once and left up. It holds the state bucket, the GitHub OIDC provider
  and CI roles, the ECR repository, and a cost budget. Together they cost a few cents a month.
- `infra/cluster` is everything billed by the hour: the VPC, the NAT gateway, the EKS cluster, and
  its nodes. It gets applied for a session and destroyed after.

## Repository layout

| Path | What it is |
|---|---|
| `infra/bootstrap/` | State bucket, GitHub OIDC provider, three CI roles, ECR repository, budget alert |
| `infra/cluster/` | VPC, EKS cluster, managed node group, add-ons, IRSA roles, CI access entry |
| `app/` | Spring Boot 4 service on Java 21, multi-stage Dockerfile, distroless runtime image |
| `k8s/namespace.yaml` | The app's namespace, applied once per cluster by an admin |
| `k8s/hello/` | Helm chart: Deployment, Service, ServiceAccount, PodDisruptionBudget |
| `.github/workflows/ci.yml` | Tests, lint, Terraform checks and plan, image build and push |
| `.github/workflows/deploy.yml` | Manual deploy to EKS with Helm, then a smoke test |
| `.github/dependabot.yml` | Monthly update PRs for every pinned version |

## How a change ships

1. **Pull request.** CI runs the app tests and lints the workflows, Dockerfile, and Helm chart. It
   runs `terraform fmt`, `validate`, `tflint`, and `plan`. It builds the image but does not push it.
2. **Merge to main.** The same checks run again. This time the image goes to ECR, tagged with the
   commit SHA.
3. **Deploy.** A manual workflow takes a commit SHA, checks that its image exists, and runs
   `helm upgrade`. If the new pods are not ready within 5 minutes, Helm rolls back. A smoke test then
   calls the service and checks that the response came from SSM.

Terraform `apply` and `destroy` never run in CI. I run them from my workstation, so I always know
when the cluster is up and billing.

## Cost

List prices for us-east-1, checked December 2026.

| Item | Rate | Per hour |
|---|---|---|
| EKS control plane | $0.10 an hour | $0.100 |
| 2 x t3.medium nodes, on-demand | $0.0416 an hour each | $0.083 |
| NAT gateway | $0.045 an hour, plus $0.045 per GB processed | $0.045 |
| Public IPv4 address for the NAT gateway | $0.005 an hour | $0.005 |
| 2 x 20 GiB gp3 root volumes | $0.08 per GB-month | $0.004 |
| **Total** | | **about $0.24** |

A full cycle of apply, test, and destroy is about an hour of billing. That comes to about 25 cents,
plus a few cents of NAT data for image pulls.

The real risk is forgetting the destroy. Left running, the cluster costs about $5.70 a day, or $175
a month. So the bootstrap stack sets up an AWS Budgets alert. It emails when actual spend passes half
of $20, or when AWS forecasts the month going over. Budgets without actions are free.

Two settings cut the hourly cost further. `node_capacity_type = "SPOT"` brings the nodes to less
than half their on-demand price. `node_count = 1` drops a node, and both replicas then share it.

## Running it

You need an AWS account where you can create IAM roles, CLI credentials for it, and these tools:
Terraform 1.11 or newer, AWS CLI v2, kubectl, Helm 4, and the GitHub CLI.

Run every command from the repo root. The `-chdir` paths fail loudly anywhere else. The commands are
written for PowerShell. In bash, only the variable syntax changes.

### 1. Bootstrap (once)

Copy `infra/bootstrap/terraform.tfvars.example` to `infra/bootstrap/terraform.tfvars`. Fill in your
GitHub username and an email address for cost alerts. The real file is gitignored.

```powershell
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply
```

This stack's state stays local, in `infra/bootstrap/terraform.tfstate`. Keep that file. If it is
lost, the resources still exist, but Terraform has to import them again before it can manage them.

### 2. GitHub settings (once)

The workflows read five values from the repo settings. Set them from the bootstrap outputs:

```powershell
$repo = "<your-github-username>/eks-terraform-pipeline"
gh variable set AWS_REGION --repo $repo --body "us-east-1"
gh variable set TF_STATE_BUCKET --repo $repo --body "$(terraform -chdir=infra/bootstrap output -raw state_bucket)"
gh secret set AWS_PLAN_ROLE_ARN --repo $repo --body "$(terraform -chdir=infra/bootstrap output -raw plan_role_arn)"
gh secret set AWS_PUSH_ROLE_ARN --repo $repo --body "$(terraform -chdir=infra/bootstrap output -raw push_role_arn)"
gh secret set AWS_DEPLOY_ROLE_ARN --repo $repo --body "$(terraform -chdir=infra/bootstrap output -raw deploy_role_arn)"
```

Role ARNs are not really secrets. They go in secrets anyway, because each one contains the account
ID, and secrets are masked in this public repo's Actions logs.

Then limit deploys to main. In the repo, open Settings, then Environments, and create `dev`. Under
deployment branches, pick selected branches and add `main`. The deploy role only trusts jobs that run
in this environment, so this setting is what stops a deploy from any other branch.

Until this step is done, CI skips the plan job and builds the image without pushing it.

### 3. Bring up the cluster

```powershell
terraform -chdir=infra/cluster init -backend-config="bucket=$(terraform -chdir=infra/bootstrap output -raw state_bucket)" -backend-config="region=us-east-1"
terraform -chdir=infra/cluster apply
```

Apply takes about 15 minutes, and most of that is the EKS control plane. Then point kubectl at the
cluster and create the app's namespace:

```powershell
aws eks update-kubeconfig --name eks-terraform-pipeline --region us-east-1
kubectl get nodes
kubectl apply -f k8s/namespace.yaml
```

The namespace is an admin step on purpose. CI can deploy into it but cannot create it.

### 4. Deploy

CI pushes an image for every commit on main. Deploy the latest one:

```powershell
gh workflow run deploy.yml --repo $repo --ref main
gh run watch --repo $repo
```

To deploy an older build, pass its SHA: `-f image_tag=<commit sha>`.

### 5. Look around

```powershell
kubectl -n hello get pods -o wide
kubectl -n hello port-forward service/hello 8080:80
```

In a second terminal, run `curl.exe http://localhost:8080/greeting`. The `source` field says `ssm`.
PowerShell 5.1 aliases `curl` to `Invoke-WebRequest`, so call `curl.exe` by name.

To watch graceful shutdown, pick one pod name from `get pods` and use three terminals:

```powershell
kubectl -n hello port-forward pod/<pod-name> 8081:8080    # terminal 1
curl.exe "http://localhost:8081/slow?seconds=12"          # terminal 2
kubectl -n hello delete pod <pod-name>                    # terminal 3, right after
```

The request in terminal 2 still returns. The delete waits for it to finish, and the Deployment
starts a replacement pod.

### 6. Tear down

```powershell
terraform -chdir=infra/cluster destroy
```

Destroy takes about 10 minutes. There is no need to uninstall the Helm release first, because
nothing in the cluster creates AWS resources. Then check that nothing from this project is still
billing:

```powershell
aws eks list-clusters --region us-east-1
aws ec2 describe-nat-gateways --region us-east-1 --filter Name=state,Values=available --query "NatGateways[].NatGatewayId"
aws ec2 describe-addresses --region us-east-1 --query "Addresses[].PublicIp"
```

The bootstrap stack stays up between sessions.

## Design choices

### Two stacks, two lifetimes

The bootstrap stack creates the bucket that remote state lives in, so its own state cannot start
there. It stays local. That is a trade I accept here: the stack has 16 resources, it rarely changes,
and anything in it can be imported again.

The cluster stack changes every session. It uses the S3 backend with native S3 locking
(`use_lockfile`). Terraform has deprecated the DynamoDB lock table, so there is none.

### No stored AWS keys

GitHub jobs and pods get AWS credentials the same way. Each one presents a signed OIDC token, and
STS trades it for a short role session (`AssumeRoleWithWebIdentity`). Only the token issuer differs.

- **CI.** The issuer is GitHub. There are three roles, one per kind of job, and each trust policy
  pins the token's `sub` claim. Plan accepts pull requests and main. Push accepts only main. Deploy
  accepts only jobs in the `dev` environment.
- **Pods.** The issuer is the cluster itself. This is IRSA. The app's role trusts exactly one
  service account, `hello` in the `hello` namespace. The VPC CNI gets its own role the same way.

### Least privilege, and where it stops

| Role | What it can do |
|---|---|
| plan | Read the cluster stack's state, and describe the resource types in it |
| push | Push images to one ECR repository |
| deploy | Describe one cluster and check that an image exists. In Kubernetes, edit one namespace |
| app (pod) | Read one SSM parameter |
| vpc-cni (pod) | The AWS-managed CNI policy, and nothing else |
| node | Join the cluster and pull images |

Where it stops: the plan role uses `ec2:Describe*` and `iam:Get*` on every resource. Listing exact
actions per resource type breaks each time a new type is added, and these calls return metadata,
not data. SSM reads do return data, so those are limited to this project's parameter path. CI plans
also run with `-lock=false`, so the plan role never needs write access to state.

### EKS written out, VPC from a module

The VPC uses `terraform-aws-modules/vpc`. It is standard networking, and the module is the common
choice for it. EKS is the part worth understanding, so the cluster, node group, launch template,
OIDC provider, add-ons, and access entries are plain resources. Every IAM role, and every policy
attached to one, is declared in this repo.

### Who can use the cluster

`authentication_mode = "API"` uses EKS access entries instead of the `aws-auth` ConfigMap. Whoever
runs `terraform apply` becomes cluster admin. Apply only runs from a workstation, so that is always
the person at the keyboard.

The CI deploy role gets `AmazonEKSEditPolicy`, scoped to the `hello` namespace. It can manage
workloads there and nothing else: no other namespaces, no RBAC changes, and no new namespaces.

That is why `k8s/namespace.yaml` is an admin step. The namespace enforces the Pod Security
Admission `restricted` standard, so any pod that runs as root or keeps Linux capabilities is
rejected. A deploy cannot turn that off.

### The cluster starts with no networking

`bootstrap_self_managed_addons = false` means EKS installs no CNI, kube-proxy, or CoreDNS on its
own. The managed add-ons in `eks.tf` install them, in an order that works:

1. The VPC CNI and kube-proxy first. They are DaemonSets, so they install fine with zero nodes.
2. Then the node group. Nodes only report Ready once the CNI runs on them.
3. CoreDNS last, because its pods need nodes to run on.

So every component is declared, and so is the order.

### Pods cannot borrow the node's role

IRSA only gives least privilege if a pod cannot fall back to the node's credentials. The launch
template requires IMDSv2 and sets the metadata hop limit to 1. A pod sits one network hop further
from the metadata service than the node does, so its requests never get a session token back, and
IMDSv2 answers nothing without one. The node role also leaves out the CNI policy, because aws-node
gets that through IRSA.

The app's `pom.xml` has a related trap. The AWS SDK for Java only reads the IRSA token when its
`sts` module is on the classpath. Without it, the SDK skips the token and tries instance metadata
next. The hop limit blocks that, so the app fails at startup instead of running as the wrong
identity.

### Why no load balancer

The Service is `ClusterIP`, and testing goes through `kubectl port-forward`. A `LoadBalancer`
Service, or an Ingress with the AWS Load Balancer Controller, makes Kubernetes create an AWS load
balancer that Terraform does not know about. Then `terraform destroy` either fails on the VPC or
leaves the load balancer running and billing. Nothing in this cluster creates AWS resources, so one
`destroy` removes everything.

A real service needs a load balancer. The fix is the AWS Load Balancer Controller with its IAM role
in Terraform, plus a teardown that deletes Ingresses before the cluster.

### Cost guards in the code

- `upgrade_policy { support_type = "STANDARD" }`. New EKS clusters default to extended support. That
  bills $0.60 an hour, six times the standard rate, once a version ages out of standard support.
  STANDARD upgrades the control plane instead. Version dates are on the
  [EKS version calendar](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html).
- One NAT gateway instead of one per zone saves about $33 a month. The cost is that if its zone
  fails, nodes in the other zone lose outbound access.
- Control plane logging is off. Turn on `api` and `audit` when debugging access.
- ECR keeps the 10 newest images.

### Build once, deploy that artifact

Images are tagged with the commit SHA, and ECR tags are immutable. The deploy workflow takes a SHA,
checks that the image exists, and ships exactly that build. Nothing is rebuilt at deploy time, and
there is no `latest` tag to guess about.

Deploys are manual because the cluster usually does not exist. A deploy on every merge would fail
most days.

Everything else that can drift is pinned. Base images are pinned by digest. Third-party actions are
pinned by commit SHA, because a tag can be moved to point at different code. Dependabot opens
monthly PRs to move the pins, and each one goes through the full CI.

### Graceful shutdown

When I moved 8 Java services to distroless images at a previous job, one defect was a shutdown
problem. A config wrapper in the image entrypoint sat between the container runtime and the JVM,
and the services exited with code 143. The fix was letting the JVM get the stop signal directly.

This repo applies the same lesson, plus the Kubernetes side of it:

- The Dockerfile uses the exec form of `ENTRYPOINT`, so `java` is PID 1 and gets SIGTERM itself.
- Kubernetes removes a pod from the Service's endpoints at the same moment it starts stopping it,
  and that change takes a few seconds to reach every node. So a `preStop` hook waits 5 seconds
  before SIGTERM is sent.
- The hook uses the kubelet's built-in `sleep` action. An `exec` hook running `sleep 5` would fail,
  because distroless has no `sleep` binary.
- After SIGTERM, Spring Boot finishes in-flight requests for up to 20 seconds. 5 plus 20 fits
  inside the 30-second grace period, with 5 seconds to spare.
- `GracefulShutdownTests` checks it. The test starts a slow request, closes the application context
  (the same path SIGTERM takes), and asserts the request still returns 200.

### Probes and resources

- Liveness and readiness are served on the main port, at `/livez` and `/readyz`. A probe on a
  separate management port can keep passing after the real port stops answering.
- Liveness never checks SSM or any other dependency. If it did, an SSM outage would restart every
  pod at once.
- A startup probe gives the JVM up to 2 minutes, and liveness checks wait for it to pass.
- The memory limit equals the request, because memory cannot be throttled, only killed.
  `-XX:MaxRAMPercentage=75` sizes the heap from that limit. The JVM default is a quarter of it.
- Pods run as non-root on a read-only root filesystem, drop all Linux capabilities, and get no
  Kubernetes API token.

### Public repo, public logs

Actions logs on a public repo are public. Every AWS step sets `mask-aws-account-id`, and the role
ARNs are stored as secrets, so the account ID stays out of the logs. Plan output still shows
resource names and settings. Nothing in this stack is secret, so I accept that here. I would not
for a real system.

## Local checks

These are the CI checks that need no AWS credentials. The one gap is hadolint, because CI runs it
in Docker.

```powershell
terraform fmt -check -recursive infra
terraform -chdir=infra/bootstrap init -backend=false
terraform -chdir=infra/bootstrap validate
terraform -chdir=infra/cluster init -backend=false
terraform -chdir=infra/cluster validate
tflint --init
tflint --recursive --config "$PWD/.tflint.hcl"
mvn -B -f app/pom.xml verify
helm lint k8s/hello --strict --values k8s/hello/ci/test-values.yaml
helm template hello k8s/hello --namespace hello --values k8s/hello/ci/test-values.yaml --output-dir rendered
kubeconform -strict -summary -kubernetes-version 1.37.0 rendered k8s/namespace.yaml
actionlint
```

## What I would change for production

- Separate AWS accounts per environment, with `apply` running in CI behind a required approval
  instead of from a workstation.
- A private-only API endpoint, with deploy runners inside the VPC.
- A NAT gateway per zone, or VPC endpoints for ECR, S3, and STS so image pulls skip NAT.
- The AWS Load Balancer Controller, an ALB with TLS, and a teardown that deletes Ingresses first.
- Autoscaling: Karpenter for nodes and a HorizontalPodAutoscaler for the app.
- Metrics and traces through OpenTelemetry, and control plane audit logs on.
- EKS Pod Identity instead of IRSA on new clusters. It needs no OIDC provider per cluster, and the
  role trust policies stay the same when a cluster is rebuilt.
- Argo CD pulling from git, instead of CI pushing with Helm.
