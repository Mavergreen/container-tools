package main

import (
	"io/ioutil"
	"os"
	"testing"

	"github.com/docker/machine/libmachine/drivers"
	"github.com/docker/machine/libmachine/state"
)

type fakeOpts struct {
	s map[string]string
	i map[string]int
	b map[string]bool
}

func (f fakeOpts) String(k string) string      { return f.s[k] }
func (f fakeOpts) StringSlice(k string) []string { return nil }
func (f fakeOpts) Int(k string) int            { return f.i[k] }
func (f fakeOpts) Bool(k string) bool          { return f.b[k] }

func TestDriverDefaultsAndClamping(t *testing.T) {
	d := NewDriver("test", "/tmp/store")
	if d.DriverName() != "hvf" {
		t.Fatalf("DriverName = %q, want hvf", d.DriverName())
	}
	if len(d.GetCreateFlags()) == 0 {
		t.Fatal("expected non-empty create flags")
	}

	err := d.SetConfigFromFlags(fakeOpts{
		s: map[string]string{"hvf-boot2docker-url": "/tmp/b2d.iso"},
		i: map[string]int{"hvf-cpu-count": 0, "hvf-memory-size": 64, "hvf-disk-size": 100},
		b: map[string]bool{},
	})
	if err != nil {
		t.Fatalf("SetConfigFromFlags: %v", err)
	}
	if d.CPU != 1 || d.Memory != 256 || d.DiskSize != 1024 {
		t.Fatalf("clamping failed: cpu=%d mem=%d disk=%d", d.CPU, d.Memory, d.DiskSize)
	}
}

func TestPickFreePortAndStoppedState(t *testing.T) {
	p, err := pickFreePort(0)
	if err != nil || p <= 0 {
		t.Fatalf("pickFreePort(0) = %d, %v", p, err)
	}

	dir, err := ioutil.TempDir("", "hvf-driver-test-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)

	d := NewDriver("m1", dir)
	st, err := d.GetState()
	if err != nil || st != state.Stopped {
		t.Fatalf("GetState = %v, %v; want Stopped", st, err)
	}
	if _, err := d.GetIP(); err != drivers.ErrHostIsNotRunning {
		t.Fatalf("GetIP when stopped = %v, want ErrHostIsNotRunning", err)
	}
	if _, err := d.GetURL(); err != drivers.ErrHostIsNotRunning {
		t.Fatalf("GetURL when stopped = %v, want ErrHostIsNotRunning", err)
	}
}
