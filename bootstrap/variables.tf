variable "federation_issuer" {
  type        = string
  description = "Entra ID is the issuer"

}

variable "federation_subject" {
  type        = string
  description = "Subject is the service connection"
}