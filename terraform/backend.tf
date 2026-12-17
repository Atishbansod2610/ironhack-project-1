terraform {
  backend "s3" {
    bucket       = "ironhack-project-1-tfstate-686699774218-us-east-1"
    key          = "ironhack-project-1/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
