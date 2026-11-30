# Work tier: local Docker Sandboxes

The cumulative work tier prepares a native Ubuntu machine for ordinary Docker
development and local Docker Sandboxes:

```bash
./setup.sh --work
./setup.sh --work --claude --codex
./setup.sh --full
./setup.sh --full --tail
```

`work` includes the lower config, bash, and dev tiers, then adds NVM with the
pinned Node release (and the npm it bundles) as its default, Docker Engine and
Docker host access, rustup with the pinned Rust toolchain as its default,
[elan for project-selected Lean toolchains and shared Mathlib builds](lean.md), and,
where sbx applies, `docker-sbx` with KVM host access and its kit builder.
Project versions (`.nvmrc`, `rust-toolchain.toml`) and other installed
releases are never changed; Node and the toolchain move only with
`versions.lock`. Tailscale is independent:
`--tail` installs its package and service without selecting work or AI.
`--full` remains exactly `--work --ai`, so add `--tail` explicitly when wanted.

Work and `--tail` require sudo. Setup itself must run as the normal account; it
invokes sudo for repository, package, service, and group operations. Docker
group membership grants root-equivalent access to the host.

## Supported host and virtualization

Local `sbx` needs native Ubuntu 24.04 or 26.04 on amd64 or arm64. Elsewhere
(WSL, Ubuntu 22.04) `--work` installs the other work tools, records sbx as not
applicable, and skips KVM access and the kit builder; verification still checks
Docker there and skips the sandbox checks. Config, bash, and dev support every
listed platform. Tailscale independently supports repository-supported Ubuntu
22.04/24.04/26.04.

See the current vendor pages for [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/),
[Docker Sandboxes installation](https://docs.docker.com/ai/sandboxes/install/),
and [Tailscale stable packages](https://pkgs.tailscale.com/stable/).

Local `sbx` execution requires hardware virtualization, kernel KVM support,
`/dev/kvm`, and active `kvm` group access. A cloud VM must expose nested
virtualization before setup runs. That is a provider/instance setting: setup
does not change the VM size, provider metadata, BIOS, kernel command line,
firewall, or device permissions, and it never fabricates `/dev/kvm`. Kernel
support may be built in, so verification does not rely only on `lsmod`.

Package installation and host readiness are separate results. Missing KVM or a
group change awaiting a new login does not turn a successful package install
into a package failure, but explicit work verification fails until local
sandbox execution is ready on a host where sbx applies.

## Installation boundaries

Setup uses Docker's signed Ubuntu APT repository for both Docker Engine and the
`docker-sbx` package. Repository preparation never removes container packages.
If Docker CE conflicts with an existing container runtime, setup prints the
packages requiring migration and stops. It preserves externally managed Docker
installations and existing daemon configuration.

`--tail` uses Tailscale's signed stable Ubuntu repository. When systemd is
managing the host, setup enables and starts `tailscaled`. It does not run
`tailscale up`, consume an auth key, enable Tailscale SSH, advertise routes,
change routing, or modify firewall policy. Tailscale installation outcomes are
recorded in the component ledger, and a later `./setup.sh --config` never turns
those records into package installation.

## Authentication and ownership

Run `sbx login` interactively after installation. Docker currently uses browser
OAuth. On Linux with a Secret Service, sandbox credentials use the desktop
keyring. On a headless host without one, `sbx` falls back automatically to a
permission-protected file under `$XDG_CONFIG_HOME/com.docker.sandboxes`
(normally `~/.config/com.docker.sandboxes`). Treat that directory as sensitive.
See Docker's [credential documentation](https://docs.docker.com/ai/sandboxes/configuration/credentials/).

Sandbox settings, images, sessions, and credentials remain user-owned and are
preserved by `uninstall-tool sbx`. Tailscale identity/enrollment under
`/var/lib/tailscale` is also preserved. Setup never owns AI, GitHub, cloud, or
Tailscale credentials.

Host Claude, Codex, plugin, hook, and configuration state does not
automatically propagate into a sandbox. The explicitly selected, portable part
travels as the `kits/ai-preferences` kit, generated from `configs/` with an
allowlist (see [the kits](../kits/README.md)); credentials never do.

## sbx version and kits

`docker-sbx` is pinned (the `sbx` row of `versions.lock`) and held in APT, since
sbx changes weekly and tools built on it, such as kits and controllers that
require an exact version, break on an unplanned upgrade. Setup installs the pin,
holds it, and records a receipt in `holds.tsv`; when the pin moves, it moves the
package and its hold. It moves only holds it has a receipt for: a hold someone
else placed (or one from before receipts) is a health finding in
`dotfiles verify`, and setup run in a terminal asks once whether to adopt it,
remembering a refusal.

The work tier also creates `sbx-kits`, a `docker-container` BuildKit builder
for building kits from source when Docker's image store has no OCI exporter
(no containerd image store): use it with `BUILDX_BUILDER=sbx-kits`. It is not
exported globally, because it would change every ordinary `docker build`.
Site buildkitd settings, such as DNS servers a corporate network requires, go in
the untracked `~/.config/dotfiles/buildkitd-sbx-kits.toml` before the builder is
created. The generic kits themselves (Claude and Codex harnesses, an LLM
gateway, the portable preferences) are in [`kits/`](../kits/README.md).

## Verification and smoke test

```bash
dotfiles verify                       # the profile's selection (work tier: Docker, sandboxes)
dotfiles verify --tier work           # the work tier, whatever the profile says
dotfiles verify --diagnose            # add bounded local sbx diagnostics
dotfiles verify --tail                # expect Tailscale too
dotfiles verify --smoke               # create, run in, and remove one sandbox
```

Verification is read-only and bounded by timeouts unless `--smoke` is supplied.
Readiness problems in the Docker, Local sandboxes, and Tailscale sections need
you rather than setup, so they exit 2 (see [maintenance](../README.md#maintenance)).
It distinguishes package absence, KVM absence/access, active versus pending
group membership, rootless versus system Docker, remote Docker contexts,
stopped services, sandbox daemon health, and optional Tailscale
enrollment/connectivity. Rootless local Docker is valid without `docker` group
membership; a reachable remote context does not satisfy local readiness.
`--diagnose` runs bounded local `sbx diagnose` without `--upload`.

`--smoke` requires existing `sbx` authentication. It creates one uniquely named
local shell sandbox without a host workspace mount, runs `uname -a`, and removes
only that sandbox with `sbx rm --force`. Local is the default backend; the command
never supplies `--cloud`. Creation, execution, and cleanup have separate
timeouts and status messages. Cleanup runs after partial creation, failure, INT,
TERM, and normal exit while preserving the original failure. SIGKILL, host
failure, or power loss can prevent trap cleanup. Initial use can download images
and consume CPU, memory, disk, and network.

## Fresh personal server

Provision native Ubuntu 24.04 or 26.04 with nested virtualization exposed, then:

```bash
curl -fsSL https://raw.githubusercontent.com/tafk7/dotfiles/main/bootstrap.sh \
  | bash -s -- --full --tail
```

Bootstrap installs Git and updates the checkout even when setup receives
`--dry-run`.

Reconnect if group membership changed, enroll Tailscale with the intended
routing/SSH policy, run `sbx login`, set the Git identity and GitHub login
(`git profile add NAME --default`), authenticate selected tools, and run
`dotfiles verify --tail`. Use `--smoke` only when image downloads
and temporary resource use are acceptable.

## Cloud CLIs

Cloud CLIs are always explicit: `--azure`, `--gcloud`, or `--aws`. Setup never
infers one from the cloud provider it runs on, and `--work`/`--full` include
none. `--azure` installs only the Azure CLI.

Azure DevOps Git credentials are parked, not installed by setup.
`bin/git-credential-azdo` gets tokens from `az` (after `az login`). To use it,
add a section per host to `~/.gitconfig.local`:

```ini
[credential "https://dev.azure.com"]
    helper = "/path/to/dotfiles/bin/git-credential-azdo"
[credential "https://example.visualstudio.com"]
    helper = "/path/to/dotfiles/bin/git-credential-azdo"
```

Microsoft's current APT support table covers Ubuntu 22.04 and 24.04, so explicit
`--azure` on 26.04 fails until Microsoft publishes support.

A real acceptance test remains manual on an authorized host: verify KVM
execution, optional Tailscale enrollment, a full logout/login, SSH disconnect
and reconnect, and reboot persistence. Hosted tests mock privileged operations
and cannot establish those lifecycle properties.
