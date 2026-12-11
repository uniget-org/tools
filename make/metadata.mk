history.json: ; $(info $(M) Creating $@...)
	@git log --format=fuller --stat 'tools/**' | jc --git-log -p \
	| jq 'map(if (.stats.files? | type == "array") then .stats.files |= (map(split("/")[1]) | map(select(. != "")) | unique) else . end)' \
	| jq '[ .[] | {commit, date, message, "tools": .stats.files} ]' \
	>history.json

metadata.json: \
		$(addsuffix /manifest-minimal.json,$(TOOLS)) \
		; $(info $(M) Creating $@...)
	@jq --slurp --compact-output --arg revision "$(GIT_COMMIT_SHA)" '{"revision": $$revision, "source": {"templates": {"asset": "oci://ghcr.io/uniget-org/tools/{{ .name }}:latest"}, "verifier": {"type": "sigstore-oci", "options": {"issuer": "https://token.actions.githubusercontent.com", "subjectRegex": "https://github\\.com/uniget-org/tools/\\.github/workflows/[^.]+\\.yml@.+"}}}, "tools": map(.tools[])}' $(addsuffix /manifest-minimal.json,$(TOOLS)) \
	>$@

metadata-renovate.json: \
		$(addsuffix /manifest.json,$(TOOLS)) \
		; $(info $(M) Creating $@...)
	@jq --slurp --compact-output --arg revision "$(GIT_COMMIT_SHA)" '{"revision": $$revision, "source": {"templates": {"asset": "oci://ghcr.io/uniget-org/tools/{{ .name }}:latest"}, "verifier": {"type": "sigstore-oci", "options": {"issuer": "https://token.actions.githubusercontent.com", "subjectRegex": "https://github\\.com/uniget-org/tools/\\.github/workflows/[^.]+\\.yml@.+"}}}, "tools": map(.tools[])}' $(addsuffix /manifest.json,$(TOOLS)) \
	>$@

%.sigstore.json: ; $(info $(M) Signing $@...)
	@set -o errexit; \
	if \
		test -n "${CI_PIPELINE_SOURCE}" && (\
		test -z "${SIGSTORE_ID_TOKEN}" ); then \
			echo "ERROR: Missing required environment variables for keyless signing on GitLab: SIGSTORE_ID_TOKEN."; \
			exit 1;  \
	fi; \
	if \
		test -n "${GITHUB_ACTIONS}" && (\
		test -z "${ACTIONS_ID_TOKEN_REQUEST_URL}" || \
		test -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN}" || \
		test -z "${GITHUB_REF_NAME}" ); then \
			echo "ERROR: Missing required environment variables for keyless signing: ACTIONS_ID_TOKEN_REQUEST_URL, ACTIONS_ID_TOKEN_REQUEST_TOKEN, GITHUB_REF_NAME."; \			exit 1;  \
			exit 1; \
	fi; \
	cosign sign-blob $* --bundle=$@ --yes; \
	chmod 0644 $@

metadata-full.json: \
		$(addsuffix /manifest-full.json,$(TOOLS)) \
		; $(info $(M) Creating $@...)
	@jq --slurp --compact-output '{"tools": map(.tools[])}' $(addsuffix /manifest-full.json,$(TOOLS)) \
	>$@

.PHONY:
metadata.json--download:%--download: \
		; $(info $(M) Downloading metadata...)
	@set -o errexit; \
	regctl manifest get ghcr.io/uniget-org/tools/metadata:main --platform=local --format=raw-body \
	| jq --raw-output '.layers[0].digest' \
	| xargs regctl blob get ghcr.io/uniget-org/tools/metadata \
	| tar --extract --gzip --to-stdout metadata.json \
	>$*

.PHONY:
metadata-full.json--download:%--download: \
		; $(info $(M) Downloading full metadata...)
	@set -o errexit; \
	$(REGCTL) manifest get ghcr.io/uniget-org/tools/metadata:full --platform=local --format=raw-body \
	| jq --raw-output '.layers[0].digest' \
	| xargs $(REGCTL) blob get ghcr.io/uniget-org/tools/metadata \
	| tar --extract --gzip --to-stdout metadata-full.json \
	>$*

$(addsuffix --metadata-full,$(ALL_TOOLS_RAW)):%--metadata-full: \
		$(TOOLS_DIR)/%/manifest-full.json \
		; $(info $(M) Updating full metadata for $*...)
	@set -o errexit; \
	MANIFEST="$$(jq --compact-output '.tools[0]' $(TOOLS_DIR)/$*/manifest-full.json)"; \
	cat metadata-full.json \
	| jq --compact-output --arg tool $* 'del(.tools[] | select(.name == $$tool))' \
	>metadata-full.json.tmp; \
	cat metadata-full.json.tmp \
	| jq --compact-output \
		--argjson manifest "$${MANIFEST}" \
		'.tools += [$$manifest]' \
	>metadata-full.json; \
	rm -f metadata-full.json.tmp

.PHONY:
metadata.json--build: \
		metadata.json \
		metadata.json.sigstore.json \
		@metadata/Dockerfile builders \
		; $(info $(M) Building metadata image for $(GIT_COMMIT_SHA)...)
	@set -o errexit; \
	if ! docker buildx build . \
			--builder uniget \
			--file @metadata/Dockerfile \
			--build-arg commit=$(GIT_COMMIT_SHA) \
			--platform linux/amd64,linux/arm64 \
			--tag $(REGISTRY)/$(REPOSITORY_PREFIX)metadata:$(DOCKER_TAG) \
			--push=$(or $(PUSH), false) \
			--provenance=false \
			--progress plain \
			>@metadata/build.log 2>&1; then \
		cat @metadata/build.log; \
		exit 1; \
	fi

.PHONY:
metadata-full.json--build: \
		metadata-full.json.sigstore.json \
		@metadata/Dockerfile builders \
		; $(info $(M) Packaging full metadata image for $(GIT_COMMIT_SHA)...)
	@set -o errexit; \
	if ! docker buildx build . \
			--builder uniget \
			--file @metadata/Dockerfile \
			--build-arg commit=$(GIT_COMMIT_SHA) \
			--build-arg file=metadata-full.json \
			--platform linux/amd64,linux/arm64 \
			--tag $(REGISTRY)/$(REPOSITORY_PREFIX)metadata:full \
			--push=$(or $(PUSH), false) \
			--provenance=false \
			--progress plain \
			>@metadata/build.log 2>&1; then \
		cat @metadata/build.log; \
		exit 1; \
	fi

.PHONY:
metadata.json--push: \
		PUSH=true
metadata.json--push: \
		metadata.json--build \
		; $(info $(M) Pushing metadata image...)

.PHONY:
metadata-full.json--push: \
		PUSH=true
metadata-full.json--push: \
		metadata-full.json--build \
		; $(info $(M) Pushing metadata image...)
