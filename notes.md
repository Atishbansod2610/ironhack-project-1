# Project Notes: Issues and Resolutions

## 1. Terraform remote state migration
**Issue:** Terraform initially used local state.  
**Resolution:** Created a private S3 bucket with versioning and encryption, configured the S3 backend with state locking, and migrated the existing state using `terraform init -migrate-state`. Verified that Terraform could read the state and that `terraform plan` reported no changes.

## 2. PostgreSQL deployment configuration
**Issue:** PostgreSQL configuration and setup needed to account for service permissions and access from the private application servers.  
**Resolution:** Updated the deployment steps to configure PostgreSQL to listen on the data server's private network interface and placed the setup SQL file in a location accessible to the PostgreSQL setup process.

## 3. Application runtime prerequisites
**Issue:** The servers needed the correct runtimes and tools before the application services could start.  
**Resolution:** Added installation steps for the required Python, Node.js/npm, and .NET runtime prerequisites to the deployment process.

## 4. Deployment order
**Issue:** The application tiers depend on services in other tiers being available first.  
**Resolution:** The deployment script provisions and checks the data tier first, then the worker tier, and finally the web tier. Health checks are performed after each tier.

## 5. Keeping generated and sensitive files out of Git
**Issue:** Local build outputs, Terraform state, SSH keys, and database credentials must not be committed.  
**Resolution:** Updated `.gitignore` to exclude Terraform state and working directories, private keys, local secrets, SSH configuration, and generated build directories. Checked the staged files before committing.

## 6. Deployment verification
The deployment script completed successfully and reported healthy data, worker, and web services. The Vote and Result web pages were reachable using the Terraform output URLs.

The script should be run a second time to verify that deployment is repeatable and idempotent.

## 7. Presentation-day cleanup
Keep the AWS infrastructure running for the presentation. After the presentation, run the Terraform destroy command and then execute `verify-teardown.sh` as required by the project instructions.

## 8. Idempotency test
Ran `./deploy.sh` a second time after the initial successful deployment. The script completed successfully again: the data, worker, and web tier health checks passed, and the Vote and Result services remained active. Existing Python dependencies and system packages were already installed.
