terraform {
  backend "s3" {
    bucket       = "votingapp-tfstate-atish-686699774218"
    key          = "ironhack-project-1/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
