# Changes elsewhere in ambiq-demos should not change the Doom image.
ifndef REVISION
REVISION := $(shell rev=$$(git log -1 --format=%h -- . 2>/dev/null); \
	if test -z "$$rev"; then rev=$$(git rev-parse --short HEAD 2>/dev/null); fi; \
	if test -z "$$rev"; then echo unknown; \
	elif git diff --quiet HEAD -- .; then echo "$$rev"; \
	else echo "$$rev-dirty"; fi)
endif
