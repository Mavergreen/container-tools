package main

import (
	"errors"
	"fmt"
	"io"
	"io/ioutil"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/docker/machine/libmachine/drivers"
	"github.com/docker/machine/libmachine/log"
	"github.com/docker/machine/libmachine/mcnflag"
	"github.com/docker/machine/libmachine/mcnutils"
	"github.com/docker/machine/libmachine/ssh"
	"github.com/docker/machine/libmachine/state"
)

const (
	defaultSSHUser     = "docker"
	defaultCPU         = 2
	defaultMemory      = 2048
	defaultDiskSize    = 20000
	defaultDockerPort  = 2376
	isoFilename        = "boot2docker.iso"
	diskFilename       = "disk.raw"
	pidFilename        = "qemu.pid"
	serialFilename     = "serial.log"
)

type Driver struct {
	*drivers.BaseDriver
	Memory         int
	CPU            int
	DiskSize       int
	Boot2DockerURL string
	QemuPath       string
	SSHPort        int
	DockerPort     int
	NoShare        bool
}

func NewDriver(hostName, storePath string) *Driver {
	return &Driver{
		Memory:     defaultMemory,
		CPU:        defaultCPU,
		DiskSize:   defaultDiskSize,
		DockerPort: defaultDockerPort,
		BaseDriver: &drivers.BaseDriver{
			MachineName: hostName,
			StorePath:   storePath,
			SSHUser:     defaultSSHUser,
		},
	}
}

func (d *Driver) DriverName() string {
	return "hvf"
}

func (d *Driver) GetCreateFlags() []mcnflag.Flag {
	return []mcnflag.Flag{
		mcnflag.StringFlag{
			EnvVar: "HVF_BOOT2DOCKER_URL",
			Name:   "hvf-boot2docker-url",
			Usage:  "URL or local path for boot2docker ISO",
			Value:  "",
		},
		mcnflag.IntFlag{
			EnvVar: "HVF_CPU_COUNT",
			Name:   "hvf-cpu-count",
			Usage:  "Number of vCPUs for the machine",
			Value:  defaultCPU,
		},
		mcnflag.IntFlag{
			EnvVar: "HVF_MEMORY_SIZE",
			Name:   "hvf-memory-size",
			Usage:  "Size of memory for host VM (in MB)",
			Value:  defaultMemory,
		},
		mcnflag.IntFlag{
			EnvVar: "HVF_DISK_SIZE",
			Name:   "hvf-disk-size",
			Usage:  "Size of disk for host VM (in MB)",
			Value:  defaultDiskSize,
		},
		mcnflag.StringFlag{
			EnvVar: "HVF_QEMU_PATH",
			Name:   "hvf-qemu-path",
			Usage:  "Path to qemu-system-x86_64 binary",
			Value:  "",
		},
		mcnflag.IntFlag{
			EnvVar: "HVF_SSH_PORT",
			Name:   "hvf-ssh-port",
			Usage:  "Host localhost port forwarded to guest SSH (0 = auto)",
			Value:  0,
		},
		mcnflag.IntFlag{
			EnvVar: "HVF_DOCKER_PORT",
			Name:   "hvf-docker-port",
			Usage:  "Host localhost port forwarded to guest Docker daemon (2376 default, 0 = auto)",
			Value:  defaultDockerPort,
		},
		mcnflag.BoolFlag{
			EnvVar: "HVF_NO_SHARE",
			Name:   "hvf-no-share",
			Usage:  "Disable 9p host folder sharing",
		},
	}
}

func (d *Driver) SetConfigFromFlags(flags drivers.DriverOptions) error {
	d.Boot2DockerURL = flags.String("hvf-boot2docker-url")
	d.CPU = flags.Int("hvf-cpu-count")
	d.Memory = flags.Int("hvf-memory-size")
	d.DiskSize = flags.Int("hvf-disk-size")
	d.QemuPath = flags.String("hvf-qemu-path")
	d.SSHPort = flags.Int("hvf-ssh-port")
	d.DockerPort = flags.Int("hvf-docker-port")
	d.NoShare = flags.Bool("hvf-no-share")
	d.SSHUser = defaultSSHUser
	if d.CPU < 1 {
		d.CPU = 1
	}
	if d.Memory < 256 {
		d.Memory = 256
	}
	if d.DiskSize < 1024 {
		d.DiskSize = 1024
	}
	return nil
}

func (d *Driver) resolveQemu() (string, error) {
	candidates := []string{
		d.QemuPath,
		os.Getenv("HVF_QEMU_PATH"),
		"/usr/local/mavergreen/bin/qemu-system-x86_64",
		filepath.Join(os.Getenv("HOME"), "qemu", "qemu-system-x86_64"),
	}
	for _, c := range candidates {
		if c == "" {
			continue
		}
		if fi, err := os.Stat(c); err == nil && !fi.IsDir() {
			return c, nil
		}
	}
	if p, err := exec.LookPath("qemu-system-x86_64"); err == nil {
		return p, nil
	}
	return "", errors.New("qemu-system-x86_64 not found (set --hvf-qemu-path or HVF_QEMU_PATH)")
}

func pickFreePort(preferred int) (int, error) {
	if preferred > 0 {
		ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", preferred))
		if err == nil {
			ln.Close()
			return preferred, nil
		}
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	defer ln.Close()
	return ln.Addr().(*net.TCPAddr).Port, nil
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	defer out.Close()
	if _, err := io.Copy(out, in); err != nil {
		return err
	}
	return out.Close()
}

func (d *Driver) PreCreateCheck() error {
	if _, err := d.resolveQemu(); err != nil {
		return err
	}
	return nil
}

func (d *Driver) Create() error {
	isoDst := d.ResolveStorePath(isoFilename)
	if d.Boot2DockerURL != "" {
		src := strings.TrimPrefix(d.Boot2DockerURL, "file://")
		if _, err := os.Stat(src); err == nil {
			if err := copyFile(src, isoDst); err != nil {
				return fmt.Errorf("copy boot2docker ISO: %v", err)
			}
		} else {
			b2d := mcnutils.NewB2dUtils(d.StorePath)
			if err := b2d.UpdateISOCache(d.Boot2DockerURL); err != nil {
				return err
			}
			if err := b2d.CopyIsoToMachineDir(d.Boot2DockerURL, d.MachineName); err != nil {
				return err
			}
		}
	} else {
		b2d := mcnutils.NewB2dUtils(d.StorePath)
		if err := b2d.CopyIsoToMachineDir("", d.MachineName); err != nil {
			return err
		}
	}

	log.Infof("Creating SSH key...")
	if err := ssh.GenerateSSHKey(d.GetSSHKeyPath()); err != nil {
		return err
	}

	log.Infof("Creating raw sparse disk (%d MB)...", d.DiskSize)
	tarBuf, err := mcnutils.MakeDiskImage(d.GetSSHKeyPath() + ".pub")
	if err != nil {
		return err
	}
	diskPath := d.ResolveStorePath(diskFilename)
	f, err := os.OpenFile(diskPath, os.O_CREATE|os.O_RDWR|os.O_TRUNC, 0644)
	if err != nil {
		return err
	}
	if _, err := f.Write(tarBuf.Bytes()); err != nil {
		f.Close()
		return err
	}
	if err := f.Truncate(int64(d.DiskSize) * 1024 * 1024); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}

	if d.SSHPort == 0 {
		p, err := pickFreePort(0)
		if err != nil {
			return err
		}
		d.SSHPort = p
	}
	if d.DockerPort == 0 {
		p, err := pickFreePort(defaultDockerPort)
		if err != nil {
			return err
		}
		d.DockerPort = p
	} else {
		p, err := pickFreePort(d.DockerPort)
		if err != nil {
			return err
		}
		d.DockerPort = p
	}
	d.IPAddress = "127.0.0.1"

	return d.Start()
}

var userTempPathOK = regexp.MustCompile(`^/[A-Za-z0-9/._+-]*$`)

func userTempGetconfArgv(euid int, sudoUser string) []string {
	if euid != 0 {
		return []string{"getconf", "DARWIN_USER_TEMP_DIR"}
	}
	if sudoUser == "" || sudoUser == "root" {
		return nil
	}
	return []string{"sudo", "-u", sudoUser, "getconf", "DARWIN_USER_TEMP_DIR"}
}

func canonicalUserTemp(raw string) (string, bool) {
	if raw == "" || !filepath.IsAbs(raw) {
		return "", false
	}
	dir, err := filepath.EvalSymlinks(raw)
	if err != nil || !userTempPathOK.MatchString(dir) {
		return "", false
	}
	if fi, err := os.Stat(dir); err != nil || !fi.IsDir() {
		return "", false
	}
	return dir, true
}

func resolveUserTempDir() string {
	argv := userTempGetconfArgv(os.Geteuid(), os.Getenv("SUDO_USER"))
	if argv == nil {
		return ""
	}
	out, err := exec.Command(argv[0], argv[1:]...).Output()
	if err != nil {
		return ""
	}
	dir, ok := canonicalUserTemp(strings.TrimSpace(string(out)))
	if !ok {
		return ""
	}
	return dir
}

func userTempMountCommand(dir string) string {
	link := "[ -L /var/folders ] || { [ -d /var/folders ] && [ -z \"$(sudo find /var/folders ! -type d | head -n 1)\" ] && sudo find /var/folders -depth -type d -exec rmdir {} \\;; [ -e /var/folders ] || sudo ln -s /private/var/folders /var/folders; }"
	return "sudo mkdir -p " + dir + " && sudo mount -t 9p -o trans=virtio,version=9p2000.L UserTemp " + dir + "; rc=$?; " + link + "; exit $rc"
}

func (d *Driver) qemuHas9p(qemu string) bool {
	cmd := exec.Command(qemu, "-device", "help")
	cmd.Env = os.Environ()
	out, err := cmd.CombinedOutput()
	if err != nil {
		return false
	}
	return strings.Contains(string(out), "virtio-9p-pci")
}

func (d *Driver) readPID() (int, error) {
	b, err := ioutil.ReadFile(d.ResolveStorePath(pidFilename))
	if err != nil {
		return 0, err
	}
	return strconv.Atoi(strings.TrimSpace(string(b)))
}

func pidAlive(pid int) bool {
	if pid <= 0 {
		return false
	}
	return syscall.Kill(pid, 0) == nil
}

func (d *Driver) GetState() (state.State, error) {
	pid, err := d.readPID()
	if err != nil || !pidAlive(pid) {
		return state.Stopped, nil
	}
	return state.Running, nil
}

func (d *Driver) Start() error {
	st, _ := d.GetState()
	if st == state.Running {
		return nil
	}
	qemu, err := d.resolveQemu()
	if err != nil {
		return err
	}
	isoPath := d.ResolveStorePath(isoFilename)
	diskPath := d.ResolveStorePath(diskFilename)
	pidPath := d.ResolveStorePath(pidFilename)
	serialPath := d.ResolveStorePath(serialFilename)
	_ = os.Remove(pidPath)

	if d.SSHPort == 0 {
		p, err := pickFreePort(0)
		if err != nil {
			return err
		}
		d.SSHPort = p
	}
	if d.DockerPort == 0 {
		p, err := pickFreePort(defaultDockerPort)
		if err != nil {
			return err
		}
		d.DockerPort = p
	}

	args := []string{
		"-accel", "hvf",
		"-cpu", "host",
		"-smp", strconv.Itoa(d.CPU),
		"-m", strconv.Itoa(d.Memory),
	}

	// Direct kernel+initrd boot avoids ISOLINUX's slow 16-bit IDE PIO read of the ~60 MB initrd.
	kernelPath := d.ResolveStorePath("vmlinuz")
	initrdPath := d.ResolveStorePath("initrd.img")
	if _, err := os.Stat(kernelPath); err != nil {
		if mnt, err := ioutil.TempDir("", "hvf-iso-"); err == nil {
			if exec.Command("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noverify", "-mountpoint", mnt, isoPath).Run() == nil {
				_ = copyFile(filepath.Join(mnt, "boot", "vmlinuz"), kernelPath)
				_ = copyFile(filepath.Join(mnt, "boot", "initrd.img"), initrdPath)
				_ = exec.Command("/usr/bin/hdiutil", "detach", "-force", mnt).Run()
			}
			_ = os.RemoveAll(mnt)
		}
	}
	if _, err := os.Stat(kernelPath); err == nil {
		if _, err2 := os.Stat(initrdPath); err2 == nil {
			args = append(args,
				"-kernel", kernelPath,
				"-initrd", initrdPath,
				"-append", "loglevel=3 console=ttyS0 console=tty0 waitusb=5:LABEL=boot2docker-data base norestore noembed",
			)
		} else {
			args = append(args, "-cdrom", isoPath, "-boot", "d")
		}
	} else {
		args = append(args, "-cdrom", isoPath, "-boot", "d")
	}

	args = append(args,
		"-device", "virtio-scsi-pci,id=scsi0",
		"-drive", fmt.Sprintf("file=%s,format=raw,if=none,id=hd0", diskPath),
		"-device", "scsi-hd,drive=hd0,bus=scsi0.0",
		"-netdev", fmt.Sprintf("user,id=n0,hostfwd=tcp:127.0.0.1:%d-:22,hostfwd=tcp:127.0.0.1:%d-:2376", d.SSHPort, d.DockerPort),
		"-device", "virtio-net-pci,netdev=n0,romfile=",
		"-display", "none",
		"-serial", "file:" + serialPath,
		"-pidfile", pidPath,
	)

	qemuDir := filepath.Dir(qemu)
	if _, err := os.Stat(filepath.Join(qemuDir, "bios-256k.bin")); err == nil {
		args = append([]string{"-L", qemuDir}, args...)
	}

	has9p := !d.NoShare && d.qemuHas9p(qemu)
	userTempDir := ""
	if has9p {
		args = append(args, "-virtfs", "local,path=/Users,mount_tag=Users,security_model=none")
		if dir := resolveUserTempDir(); dir != "" {
			userTempDir = dir
			args = append(args, "-virtfs", "local,path="+dir+",mount_tag=UserTemp,security_model=none")
		}
	}

	logFile, err := os.OpenFile(d.ResolveStorePath("qemu.log"), os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0644)
	if err != nil {
		return err
	}

	cmd := exec.Command(qemu, args...)
	cmd.Env = os.Environ()
	cmd.Stdout = logFile
	cmd.Stderr = logFile
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}

	log.Infof("Starting HVF VM (%d MB, %d vCPUs, ssh=127.0.0.1:%d, docker=127.0.0.1:%d)...",
		d.Memory, d.CPU, d.SSHPort, d.DockerPort)
	if err := cmd.Start(); err != nil {
		logFile.Close()
		return fmt.Errorf("start qemu: %v", err)
	}
	logFile.Close()

	exitCh := make(chan error, 1)
	go func() {
		exitCh <- cmd.Wait()
	}()

	d.IPAddress = "127.0.0.1"

	deadline := time.Now().Add(120 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case err := <-exitCh:
			b, _ := ioutil.ReadFile(d.ResolveStorePath("qemu.log"))
			return fmt.Errorf("qemu exited during boot (%v): %s", err, strings.TrimSpace(string(b)))
		default:
		}
		if _, err := drivers.RunSSHCommandFromDriver(d, "true"); err == nil {
			if has9p {
				_, _ = drivers.RunSSHCommandFromDriver(d,
					"sudo mkdir -p /Users && sudo mount -t 9p -o trans=virtio,version=9p2000.L Users /Users")
				if userTempDir != "" {
					if _, err := drivers.RunSSHCommandFromDriver(d, userTempMountCommand(userTempDir)); err != nil {
						log.Warnf("cannot mount temp folder %s in the VM (%v); binds from it won't work", userTempDir, err)
					}
				}
			}
			return nil
		}
		time.Sleep(1 * time.Second)
	}
	return errors.New("timed out waiting for HVF VM SSH")
}

func (d *Driver) Stop() error {
	pid, err := d.readPID()
	if err != nil || !pidAlive(pid) {
		_ = os.Remove(d.ResolveStorePath(pidFilename))
		return nil
	}
	_, _ = drivers.RunSSHCommandFromDriver(d, "sudo poweroff")
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		if !pidAlive(pid) {
			_ = os.Remove(d.ResolveStorePath(pidFilename))
			return nil
		}
		time.Sleep(500 * time.Millisecond)
	}
	_ = syscall.Kill(pid, syscall.SIGTERM)
	deadline = time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if !pidAlive(pid) {
			_ = os.Remove(d.ResolveStorePath(pidFilename))
			return nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return d.Kill()
}

func (d *Driver) Kill() error {
	pid, err := d.readPID()
	if err == nil && pidAlive(pid) {
		_ = syscall.Kill(pid, syscall.SIGKILL)
		deadline := time.Now().Add(5 * time.Second)
		for time.Now().Before(deadline) && pidAlive(pid) {
			time.Sleep(100 * time.Millisecond)
		}
	}
	_ = os.Remove(d.ResolveStorePath(pidFilename))
	return nil
}

func (d *Driver) Remove() error {
	_ = d.Kill()
	return nil
}

func (d *Driver) Restart() error {
	if err := d.Stop(); err != nil {
		return err
	}
	return d.Start()
}

func (d *Driver) GetIP() (string, error) {
	st, err := d.GetState()
	if err != nil {
		return "", err
	}
	if st != state.Running {
		return "", drivers.ErrHostIsNotRunning
	}
	return "127.0.0.1", nil
}

func (d *Driver) GetSSHHostname() (string, error) {
	return d.GetIP()
}

func (d *Driver) GetSSHPort() (int, error) {
	if d.SSHPort == 0 {
		return 22, nil
	}
	return d.SSHPort, nil
}

func (d *Driver) GetURL() (string, error) {
	ip, err := d.GetIP()
	if err != nil {
		return "", err
	}
	port := d.DockerPort
	if port == 0 {
		port = defaultDockerPort
	}
	return fmt.Sprintf("tcp://%s:%d", ip, port), nil
}
