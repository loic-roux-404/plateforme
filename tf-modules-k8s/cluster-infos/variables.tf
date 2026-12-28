variable "label_selector" {
  description = "Instance label of the ingress-nginx release; the module reads its pod's hostIP as the ingress controller IP."
  default     = "rke2-ingress-nginx"
}
