# Project 1: Voting App on AWS

## Project overview

This project deploys the Example Voting App on AWS using Terraform and automates application deployment with a Bash script.

The infrastructure uses three EC2 instances across public and private subnets. The application consists of five services:

- **Vote** — Python web application.
- **Worker** — .NET application that processes votes.
- **Result** — Node.js web application.
- **Redis** — stores incoming votes.
- **PostgreSQL** — stores processed votes.

The original application was used as the foundation. A small frontend adjustment was made to allow repeated voting in every-click mode. Infrastructure and service configuration are managed separately.

## Architecture

```mermaid
flowchart TB
    Internet((Internet))
    subgraph AWS["AWS - us-east-1"]
        IGW["Internet Gateway"]
        subgraph VPC["VPC"]
            subgraph Public["Public subnet"]
                WEB["Web EC2<br/>Public IP<br/>Vote :80<br/>Result :8080"]
                NAT["NAT Gateway"]
            end
            subgraph PrivateWorker["Private worker subnet"]
                WORKER["Worker EC2<br/>Worker service"]
            end
            subgraph PrivateData["Private data subnet"]
                DATA["Data EC2<br/>Redis :6379<br/>PostgreSQL :5432"]
            end
        end
    end

    Internet --> IGW
    IGW --> WEB
    WEB -->|Redis TCP 6379| DATA
    WORKER -->|Redis TCP 6379| DATA
    WORKER -->|PostgreSQL TCP 5432| DATA
    WEB -->|PostgreSQL TCP 5432| DATA
    WEB -->|SSH TCP 22 - jump host| WORKER
    WEB -->|SSH TCP 22 - jump host| DATA
    NAT --> IGW
    WORKER -. outbound via NAT .-> NAT
    DATA -. outbound via NAT .-> NAT

```

### Network and security

- Web is in the public subnet and has a public IP.
- Worker and Data are in private subnets with no public IPs.
- The Internet Gateway provides public connectivity.
- The NAT Gateway allows private instances outbound internet access.
- Web allows HTTP port 80 and Result port 8080. SSH is restricted to the administrator's IP.
- Worker and Data SSH access is restricted to the Web security group through the jump host.
- Data ports 6379 (Redis) and 5432 (PostgreSQL) are restricted to application server security groups.

### Application traffic

1. Users access Vote over HTTP port 80.
2. Vote sends incoming votes to Redis on port 6379.
3. Worker reads votes from Redis and stores processed votes in PostgreSQL on port 5432.
4. Result reads processed votes from PostgreSQL and serves the results on port 8080.

## Repository structure

| Path | Description |
|---|---|
| `app/` | Original application source code |
| `terraform/` | AWS infrastructure and backend configuration |
| `deploy.sh` | Automated deployment script |
| `systemd/` | systemd service unit files |
| `verify-teardown.sh` | AWS teardown verification |

## Prerequisites

- AWS CLI configured with project credentials
- Terraform
- Git and SSH client
- .NET SDK 10

The S3 backend bucket `votingapp-tfstate-atish-686699774218` must exist in `us-east-1` before Terraform initialization. The bucket uses versioning, server-side encryption, and public access blocking.

## Provision infrastructure

Run from the repository root:

```bash
terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan
terraform -chdir=terraform apply
```

Review the plan and approve the apply when prompted.

View infrastructure outputs:

```bash
terraform -chdir=terraform output
```

## Build and deploy

Build the Worker application:

```bash
dotnet publish app/worker/Worker.csproj -c Release -o ./build/worker
```

Create the local database password file. Do not commit or share its contents:

```bash
mkdir -p .secrets
read -rsp "Database password: " DB_PASSWORD
printf '%s' "$DB_PASSWORD" > .secrets/db_password
unset DB_PASSWORD
chmod 600 .secrets/db_password
```

Deploy the services:

```bash
./deploy.sh
```

The deployment script configures Data first, Worker second, and Web last, with health checks after each tier.

## Access the applications

Retrieve the application URLs:

```bash
terraform -chdir=terraform output -raw vote_url
terraform -chdir=terraform output -raw result_url
```

Open the resulting URLs in a browser.

## Access private servers

Worker and Data are private and must be accessed through the Web server jump host.

Using the local SSH configuration:

```bash
ssh -F ssh_config votingapp-worker
ssh -F ssh_config votingapp-data
```

The local `ssh_config` and private SSH key must not be committed to Git.

View Worker logs:

```bash
sudo journalctl -u votingapp-worker -f
```

Check Worker service status:

```bash
sudo systemctl status votingapp-worker
```

## Verification

Run the project verification script:

```bash
./verify.sh
```

Resolve any reported failures before submission.

## Teardown

After the demonstration and submission, destroy the Terraform-managed infrastructure:

```bash
terraform -chdir=terraform destroy
```

Then verify teardown:

```bash
./verify-teardown.sh
```

The expected final confirmation is:

```text
TEARDOWN VERIFIED
```

AWS resources such as EC2 instances and the NAT Gateway can incur charges while running. Destroy the infrastructure when it is no longer needed.

## Security notes

- Never commit private SSH keys, Terraform state files, database passwords, or local secret files.
- Keep the S3 state bucket private and encrypted.
- Keep private application and database services inaccessible from the public internet.
- Use the Web server jump host for private-instance administration.
