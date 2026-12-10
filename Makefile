VERSION=$(shell git describe --tags --always --dirty)

build-local:
	CGO_ENABLED=0 go build \
		-ldflags "-s -w -X go.qbee.io/client.Version=$(VERSION)" \
		-trimpath \
		-o bin/qbee-cli \
		./cmd

build-all:
	$(MAKE) GOOS=darwin GOARCH=amd64 build
	$(MAKE) GOOS=darwin GOARCH=arm64 build
	$(MAKE) GOOS=linux GOARCH=amd64 build
	$(MAKE) GOOS=linux GOARCH=arm64 build
	$(MAKE) GOOS=windows GOARCH=amd64 build

build:
	CGO_ENABLED=0 go build \
		-ldflags "-s -w -X go.qbee.io/client.Version=$(VERSION)" \
		-trimpath \
		-o bin/qbee-cli-$(VERSION).$(GOOS)-$(GOARCH) \
		./cmd

test:
	go test ./...

lint:
	docker run --rm -v $(shell pwd):/app -w /app golangci/golangci-lint:v1.64.5 golangci-lint run

# Release: tag origin/main and push only that tag.
#   make release                  next free tag, starting at the current ISO week
#   make release TAG=<tag>        use exactly this tag (v1.YYYY.W)
#   make release DRY_RUN=1        show the tag and commit, change nothing
.PHONY: release
release: export REL_TAG = $(TAG)
release: export REL_DRY_RUN = $(DRY_RUN)
release:
	@$(SHELL) -c "$$RELEASE_SCRIPT"

define RELEASE_SCRIPT
set -eu

# Print the tag for ISO year $$1 and ISO week $$2 (week without leading zero).
fmt() {
  printf 'v1.%s.%d\n' "$$1" "$$2"
}

# Check the tag format.
valid() {
  printf '%s\n' "$$1" | grep -Eq '^v1\.202[0-9]\.([1-9]|[1-4][0-9]|5[0-3])$$'
}

# Print 53 when the ISO year $$1 has 53 weeks (December 28 is always in the last week), else 52.
weeks_in_year() {
  if date -d 2000-01-01 +%V >/dev/null 2>&1; then
    last=$$(date -d "$$1-12-28" +%V)
  else
    last=$$(date -j -f %Y-%m-%d "$$1-12-28" +%V)
  fi
  if [ "$$last" = 53 ]; then echo 53; else echo 52; fi
}

git fetch --quiet origin +refs/heads/main:refs/remotes/origin/main
raw=$$(git ls-remote --tags origin)
remote_tags=$$(printf '%s\n' "$$raw" | sed 's|.*refs/tags/||; s|\^{}$$||')
local_tags=$$(git tag)

# A tag is taken when it exists on the remote or locally.
taken() {
  printf '%s\n%s\n' "$$remote_tags" "$$local_tags" | grep -Fxq -- "$$1"
}

# Anything other than 1 is refused, so that a typo never starts a release.
case "$$REL_DRY_RUN" in
  ""|1) ;;
  *) echo "Error: DRY_RUN must be 1, got '$$REL_DRY_RUN'" >&2; exit 1 ;;
esac

if [ -n "$$REL_TAG" ]; then
  tag=$$REL_TAG
  valid "$$tag" || { echo "Error: '$$tag' is not a valid tag, expected v1.YYYY.W" >&2; exit 1; }
  if printf '%s\n' "$$remote_tags" | grep -Fxq -- "$$tag"; then
    echo "Error: tag $$tag already exists on origin" >&2; exit 1
  fi
  if taken "$$tag"; then
    echo "Error: tag $$tag exists only in this clone, remove it with: git tag -d $$tag" >&2; exit 1
  fi
else
  now=$$(date "+%G %V")
  year=$${now% *}
  week=$${now#* }
  week=$${week#0}
  tag=$$(fmt "$$year" "$$week")
  # Move to the next ISO week until the tag is free.
  while taken "$$tag"; do
    week=$$((week + 1))
    if [ "$$week" -gt "$$(weeks_in_year "$$year")" ]; then
      year=$$((year + 1))
      week=1
    fi
    tag=$$(fmt "$$year" "$$week")
  done
fi

sha=$$(git rev-parse --verify origin/main)
short=$$(git show -s --format='%h %s' "$$sha")

if [ "$$REL_DRY_RUN" = 1 ]; then
  echo "Dry run: would tag $$tag on origin/main ($$short)"
  exit 0
fi

# A pushed tag starts the release, so ask first.
printf 'Push tag %s on origin/main (%s)? [y/N] ' "$$tag" "$$short"
read -r answer || answer=
case "$$answer" in
  y|Y) ;;
  *) echo "Aborted, nothing was tagged." >&2; exit 1 ;;
esac

git tag "$$tag" "$$sha"
if ! git push --no-follow-tags origin "refs/tags/$$tag"; then
  git tag -d "$$tag" >/dev/null
  echo "Error: could not push tag $$tag" >&2
  exit 1
fi
echo "Pushed tag $$tag on origin/main ($$short)"
endef
export RELEASE_SCRIPT
