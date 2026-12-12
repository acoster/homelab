// Command composelint checks the compose files in this repo for conflicts
// that Docker Compose cannot see, because they span stacks and hosts:
// published ports, macvlan addresses and MACs, container names, Traefik
// router names and hostnames. It also warns about published Traefik routers
// with no authentication.
//
//	go -C tools/composelint run .   exit 1 on conflicts; warnings do not fail
//
// The repo root is found by walking up from the current directory to the
// first one that has a hosts/ directory; -root overrides that.
package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"path/filepath"
)

func main() {
	root := flag.String("root", "", "repo root (default: the nearest parent directory with a hosts/ directory)")
	flag.Parse()

	if err := run(*root); err != nil {
		fmt.Fprintln(os.Stderr, "composelint:", err)
		os.Exit(1)
	}
}

func run(root string) error {
	if root == "" {
		var err error
		if root, err = findRoot(); err != nil {
			return err
		}
	}
	data, err := Load(context.Background(), root)
	if err != nil {
		return err
	}
	errs, warns := Lint(data)
	for _, e := range errs {
		fmt.Fprintln(os.Stderr, e)
	}
	for _, w := range warns {
		fmt.Fprintln(os.Stderr, "warning:", w)
	}
	if len(errs) > 0 {
		return fmt.Errorf("%d conflict(s) found", len(errs))
	}
	return nil
}

// findRoot walks up from the working directory to the repo root, which is the
// first directory containing hosts/.
func findRoot() (string, error) {
	dir, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for {
		if info, err := os.Stat(filepath.Join(dir, "hosts")); err == nil && info.IsDir() {
			return dir, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", fmt.Errorf("no hosts/ directory in the working directory or any parent; run inside the repo or pass -root")
		}
		dir = parent
	}
}
