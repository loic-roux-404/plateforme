// terraform-provider-t3 manages T3 Code peer links over the server's
// orchestration API (HTTP mint + WebSocket RPC), no SSH and no remote CLI.
package main

import (
	"context"
	"flag"
	"log"

	"github.com/hashicorp/terraform-plugin-framework/providerserver"
	"github.com/loic-roux-404/k3s-paas/tf-providers/t3/internal/provider"
)

func main() {
	var debug bool
	flag.BoolVar(&debug, "debug", false, "run with support for debuggers")
	flag.Parse()

	opts := providerserver.ServeOpts{
		Address: "registry.terraform.io/loic-roux-404/t3",
		Debug:   debug,
	}
	if err := providerserver.Serve(context.Background(), provider.New, opts); err != nil {
		log.Fatal(err)
	}
}