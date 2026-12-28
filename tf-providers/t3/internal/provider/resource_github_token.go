package provider

import (
	"context"
	"fmt"
	"strings"

	"github.com/hashicorp/terraform-plugin-framework/resource"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/planmodifier"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/stringplanmodifier"
	"github.com/hashicorp/terraform-plugin-framework/types"
	"github.com/hashicorp/terraform-plugin-log/tflog"
)

type githubTokenResource struct {
	clients map[string]*client
}

func NewGithubTokenResource() resource.Resource { return &githubTokenResource{} }

func (r *githubTokenResource) Metadata(_ context.Context, req resource.MetadataRequest, resp *resource.MetadataResponse) {
	resp.TypeName = req.ProviderTypeName + "_github_token"
}

type githubTokenModel struct {
	Environment types.String `tfsdk:"environment"`
	Host        types.String `tfsdk:"host"`
	Token       types.String `tfsdk:"token"`
}

func (r *githubTokenResource) Schema(_ context.Context, _ resource.SchemaRequest, resp *resource.SchemaResponse) {
	resp.Schema = schema.Schema{
		Description: "GitHub token for one environment's T3 source-control integration (pull requests, issues). " +
			"Written through server.updateSettings; the server stores it in its secret store and redacts reads. " +
			"The environment's bearer session needs the settings:write scope.",
		Attributes: map[string]schema.Attribute{
			"environment": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{stringplanmodifier.RequiresReplace()},
				Description: "Environment key (provider environments map) whose server holds the token.",
			},
			"host": schema.StringAttribute{
				// Optional+Computed, no schema default: the default lives in
				// normalizeHost so the vendored framework needs no extra package.
				Optional: true, Computed: true,
				PlanModifiers: []planmodifier.String{stringplanmodifier.RequiresReplace()},
				Description:   "GitHub host the token applies to (default github.com; GitHub Enterprise: its hostname). Lowercased, like the server stores it.",
			},
			"token": schema.StringAttribute{
				Required: true, Sensitive: true,
				Description: "GitHub personal access token. Changes update in place; reads cannot compare it (redacted server-side).",
			},
		},
	}
}

func (r *githubTokenResource) Configure(_ context.Context, req resource.ConfigureRequest, resp *resource.ConfigureResponse) {
	if req.ProviderData == nil {
		return
	}
	clients, ok := req.ProviderData.(map[string]*client)
	if !ok {
		resp.Diagnostics.AddError("Unexpected provider data", fmt.Sprintf("%T", req.ProviderData))
		return
	}
	r.clients = clients
}

func (r *githubTokenResource) env(key string) (*client, error) {
	c, ok := r.clients[key]
	if !ok {
		return nil, fmt.Errorf("environment %q not in provider environments", key)
	}
	return c, nil
}

// normalizeHost matches the server's byHost key normalization and applies
// the default host when unset.
func normalizeHost(h string) string {
	h = strings.ToLower(strings.TrimSpace(h))
	if h == "" {
		return "github.com"
	}
	return h
}

func (r *githubTokenResource) Create(ctx context.Context, req resource.CreateRequest, resp *resource.CreateResponse) {
	var plan githubTokenModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(plan.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	plan.Host = types.StringValue(normalizeHost(plan.Host.ValueString()))
	if err := c.setGithubToken(ctx, plan.Host.ValueString(), plan.Token.ValueString()); err != nil {
		resp.Diagnostics.AddError("Set GitHub token failed", err.Error())
		return
	}
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *githubTokenResource) Read(ctx context.Context, req resource.ReadRequest, resp *resource.ReadResponse) {
	var state githubTokenModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(state.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	present, err := c.githubTokenPresent(ctx, state.Host.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Read settings failed", err.Error())
		return
	}
	if !present {
		resp.State.RemoveResource(ctx)
		return
	}
	resp.Diagnostics.Append(resp.State.Set(ctx, &state)...)
}

func (r *githubTokenResource) Update(ctx context.Context, req resource.UpdateRequest, resp *resource.UpdateResponse) {
	var plan githubTokenModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(plan.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	plan.Host = types.StringValue(normalizeHost(plan.Host.ValueString()))
	if err := c.setGithubToken(ctx, plan.Host.ValueString(), plan.Token.ValueString()); err != nil {
		resp.Diagnostics.AddError("Update GitHub token failed", err.Error())
		return
	}
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *githubTokenResource) Delete(ctx context.Context, req resource.DeleteRequest, resp *resource.DeleteResponse) {
	var state githubTokenModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(state.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	if err := c.setGithubToken(ctx, state.Host.ValueString(), ""); err != nil {
		// A down server must not block the destroy (peer_link Delete pattern).
		tflog.Warn(ctx, "clear GitHub token failed; removing from state anyway", map[string]any{"err": err.Error()})
	}
}
