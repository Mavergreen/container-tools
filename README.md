# Container Tools for Mavericks

Docker runtime and CLI tools for Mac OS X 10.9 Mavericks.

(Docker Desktop for Mac requires macOS 14 Sonoma or later.)

## How to use

Container Tools runs the Docker VM using **Hypervisor for Mavericks** and **QEMU** automatically when both are installed, or **VMware Fusion 8.5** otherwise.

1. Install **Hypervisor for Mavericks** and **QEMU** (or select "Get VMware Fusion..." from the Container Tools menu)
2. In the Container Tools menu, within a minute, you'll see "Docker: Starting..."
3. Wait for it to say "Docker: Running"

On reboot, the Docker VM and the Container Tools menu will start automatically.

## Included

- `docker`
- `docker compose`
- `docker buildx`, so `docker build` uses BuildKit
- `docker-machine`
- `lazydocker`
- `docked`: `docked IMAGE [COMMAND...]` runs one command in a throwaway container on the files in the current folder. It's shorthand for `docker run --rm -it --network host -v "$PWD":/work -w /work IMAGE [COMMAND...]` (`-t` only at a terminal, so piping works), and it makes sure Docker is ready first. The Docker VM can see only folders under `/Users` and your temp folder (`$TMPDIR`); elsewhere, `docked` warns that `/work` will be empty.

## Coming from Mavericks Forever

If you're using Wowfunhappy's Docker for Mavericks (from which this repo is derived), Container Tools handles the update for you:

- Your `default` VM gets renamed to `container-tools` with its data intact (if it's running, a notification asks you to `docker-machine stop default` first)
- Your shell profile's `eval "$(docker-machine env ...)"` lines get commented out (with a backup as `<profile>.premigrate`)

## Resource sizing

The tested starting baseline for GUI workloads (Signal, 1Password, etc.) is **2 GiB RAM and two vCPUs**. The first time the Docker VM is created with fewer resources than this, Container Tools notifies you. 4 GiB and two vCPUs offer additional headroom for heavier or concurrent use.

There is no established host minimum: a lightly loaded Mac can run the VM below this baseline, but host RAM pressure, swap activity, and disk fill rate all affect performance. Watch Activity Monitor if things feel sluggish.

**To adjust resources:** open Mavericks Container Tools from the menu-bar icon, then choose **Preferences…** in its app menu. Pick Memory and CPUs and click **Apply**; if Docker has to restart for the change, you're asked first, and running containers stop. From the command line: `docker-machine-ctl resize --memory MB --cpus N` (add `--restart` to allow the restart). Raising VM RAM also grows the VM's `.vmem` file on disk; **Start Docker** will refuse if the Mac lacks sufficient free space.

**Size automatically** (in Preferences; on for a new VM) grows the VM while it's busy and, after days of light use, shrinks it at the next restart. Choosing a size yourself turns it off.

**Container shared memory:** Each Porthole app container is started with `--shm-size 512m`. This sets an upper bound on `/dev/shm`; it does not reserve RAM ahead of time. (256 MiB was tested as a reference value; there is no 64 MiB production default.) Changing the SHM limit for an existing container requires stopping and recreating it with its named volumes intact — an intentional step, not something that happens automatically. Moving a monitor between displays does not restart apps.

## Troubleshooting

- Logs: `~/Library/Logs/Mavergreen/container-tools/bootstrap.log`
- Diagnostics: open Mavericks Container Tools, then **View → Show Diagnostics** (or `docker-machine-ctl diagnostics`)
- CPU and RAM: see Resource sizing above
