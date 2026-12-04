# Private image registries for the two services.
resource "aws_ecr_repository" "service" {
  #checkov:skip=CKV_AWS_136:Images are encrypted with the AWS managed KMS key; a customer managed key is a future improvement.
  for_each             = toset(["collector", "api"])
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE" # a tag can never be pointed at a different image
  force_delete         = true        # lets the app layer be destroyed between job hunts

  image_scanning_configuration {
    scan_on_push = true # second scan, inside AWS, on every image
  }

  encryption_configuration {
    encryption_type = "KMS"
  }
}

# Keep the last 15 images per service and delete older ones (storage cost).
resource "aws_ecr_lifecycle_policy" "service" {
  for_each   = aws_ecr_repository.service
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 15 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 15
      }
      action = { type = "expire" }
    }]
  })
}
