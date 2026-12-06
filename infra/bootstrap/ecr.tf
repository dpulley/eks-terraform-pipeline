# The image registry lives here, not in the cluster stack, so CI can build and
# push on every merge to main even while no cluster exists. A deploy later
# ships an image that was already built and scanned: build once, deploy that
# same artifact.

resource "aws_ecr_repository" "app" {
  name = "${var.project}/hello"

  # A tag can be written once. The pipeline tags each image with its commit
  # SHA, so a tag always names one exact build, and a re-push cannot change
  # what a running pod was started from.
  image_tag_mutability = "IMMUTABLE"

  # Basic scanning checks the image's OS packages for known CVEs on every
  # push, at no charge. It does not look inside the jar; Amazon Inspector's
  # enhanced scanning would, for a fee.
  image_scanning_configuration {
    scan_on_push = true
  }

  # Every image can be rebuilt from git, so deleting the repository with
  # images still in it is acceptable here. A shared registry would not get this.
  force_delete = true
}

# Keep storage cost flat: only the 10 newest images survive.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the 10 most recent images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = {
        type = "expire"
      }
    }]
  })
}
