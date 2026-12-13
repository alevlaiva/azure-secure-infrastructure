variable "alert_email" {
  type        = string
  description = "Email address that receives Azure Monitor alerts. Set as a secret pipeline variable, never in the repo."
  sensitive   = true
}
