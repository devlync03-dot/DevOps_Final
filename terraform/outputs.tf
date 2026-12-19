output "alb_dns_name" {
  description = "Public DNS name of the Application Load Balancer."
  value       = aws_lb.app.dns_name
}

output "autoscaling_group_name" {
  description = "Name of the application Auto Scaling Group."
  value       = aws_autoscaling_group.app.name
}

output "github_deploy_role_arn" {
  description = "IAM role ARN to configure as the GitHub Actions AWS_DEPLOY_ROLE_ARN variable."
  value       = aws_iam_role.github_deploy.arn
}

output "image_tag_parameter_name" {
  description = "SSM String parameter updated by the CD workflow."
  value       = var.image_tag_parameter_name
}
