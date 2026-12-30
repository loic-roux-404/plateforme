package provider

import (
	"context"
	"net/url"

	"github.com/hashicorp/terraform-plugin-framework/datasource"
	"github.com/hashicorp/terraform-plugin-framework/path"
	"github.com/hashicorp/terraform-plugin-framework/provider"
	"github.com/hashicorp/terraform-plugin-framework/provider/schema"
	"github.com/hashicorp/terraform-plugin-framework/resource"
	"github.com/hashicorp/terraform-plugin-framework/types"
)

type t3Provider struct{}

// New builds the provider. Configuration is a map of environments, each with
// the server URL and a bearer session token (t3 auth session issue --scope
// access:read --scope access:write --scope orchestration:read --scope
// settings:write). Tokens are operator-managed secrets
// (SOPS in the wrapper), never minted by the provider.
func New() provider.Provider { return &t3Provider{} }

func (p *t3Provider) Metadata(_ context.Context, _ provider.MetadataRequest, resp *provider.MetadataResponse) {
	resp.TypeName = "t3"
}

func (p *t3Provider) Schema(_ context.Context, _ provider.SchemaRequest, resp *provider.SchemaResponse) {
	resp.Schema = schema.Schema{
		Description: "T3 Code peer links, GitHub source-control tokens and projects over the orchestration API (HTTP + WebSocket RPC).",
		Attributes: map[string]schema.Attribute{
			"environments": schema.MapNestedAttribute{
				Required:    true,
				Description: "T3 servers keyed by environment name.",
				NestedObject: schema.NestedAttributeObject{
					Attributes: map[string]schema.Attribute{
						"url": schema.StringAttribute{
							Required:    true,
							Description: "Address peers use to reach this server — what a link to it points at (https://t3.mesh.<domain>).",
						},
						"api_url": schema.StringAttribute{
							Optional:    true,
							Description: "Where Terraform talks to this server's API (default: url). Set a loopback address for the machine Terraform runs on.",
						},
						"token": schema.StringAttribute{
							Required:    true,
							Sensitive:   true,
							Description: "Bearer session with access:read + access:write + orchestration:read scopes (+ settings:write for t3_github_token).",
						},
					},
				},
			},
		},
	}
}

type envModel struct {
	URL    types.String `tfsdk:"url"`
	APIURL types.String `tfsdk:"api_url"`
	Token  types.String `tfsdk:"token"`
}

type providerModel struct {
	Environments map[string]envModel `tfsdk:"environments"`
}

func (p *t3Provider) Configure(ctx context.Context, req provider.ConfigureRequest, resp *provider.ConfigureResponse) {
	var cfg providerModel
	resp.Diagnostics.Append(req.Config.Get(ctx, &cfg)...)
	if resp.Diagnostics.HasError() {
		return
	}
	clients := map[string]*client{}
	for name, env := range cfg.Environments {
		u := env.URL.ValueString()
		parsed, err := url.Parse(u)
		if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
			resp.Diagnostics.AddAttributeError(
				path.Root("environments").AtMapKey(name).AtName("url"),
				"Invalid environment URL", name+": "+u)
			continue
		}
		if env.Token.ValueString() == "" {
			resp.Diagnostics.AddAttributeError(
				path.Root("environments").AtMapKey(name).AtName("token"),
				"Empty token", name+": issue one with t3 auth session issue")
			continue
		}
		// API endpoint: api_url when set (loopback for the machine Terraform
		// runs on), else the peer address.
		api := u
		if a := env.APIURL.ValueString(); a != "" {
			parsed, err := url.Parse(a)
			if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
				resp.Diagnostics.AddAttributeError(
					path.Root("environments").AtMapKey(name).AtName("api_url"),
					"Invalid API URL", name+": "+a)
				continue
			}
			api = a
		}
		clients[name] = newClient(api, u, env.Token.ValueString())
	}
	if resp.Diagnostics.HasError() {
		return
	}
	resp.ResourceData = clients
	resp.DataSourceData = clients
}

func (p *t3Provider) Resources(_ context.Context) []func() resource.Resource {
	return []func() resource.Resource{NewPeerLinkResource, NewGithubTokenResource, NewProjectResource}
}

func (p *t3Provider) DataSources(_ context.Context) []func() datasource.DataSource {
	return nil
}
