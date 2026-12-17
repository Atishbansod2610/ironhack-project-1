# DONE FOR YOU: the region. verify-teardown.sh reads it from here, so set it only here.
# Add your own variables below (for example, the address that may SSH in).
variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}
variable "my_ip" {
  description = "My public IP address allowed to SSH into the web server"
  type        = string
  default     = "141.70.47.62/32"
}
