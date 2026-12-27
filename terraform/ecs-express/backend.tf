# Supplied at terraform init by the CD workflow. The bucket exists independently
# of this deployment; Terraform cannot bootstrap its own backend in this module.
terraform {
  backend "s3" {}
}
