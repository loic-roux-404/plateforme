package provider

import (
	"context"
	"fmt"
	"slices"
	"time"

	"github.com/hashicorp/terraform-plugin-framework/diag"
	"github.com/hashicorp/terraform-plugin-framework/resource"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/booldefault"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/boolplanmodifier"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/planmodifier"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/stringplanmodifier"
	"github.com/hashicorp/terraform-plugin-framework/schema/validator"
	"github.com/hashicorp/terraform-plugin-framework/types"
	"github.com/hashicorp/terraform-plugin-log/tflog"
)

var accessLevels = []string{"read-only", "approval-required", "auto-accept-edits", "auto", "full-access"}

type peerLinkResource struct {
	clients map[string]*client
}

func NewPeerLinkResource() resource.Resource { return &peerLinkResource{} }

func (r *peerLinkResource) Metadata(_ context.Context, req resource.MetadataRequest, resp *resource.MetadataResponse) {
	resp.TypeName = req.ProviderTypeName + "_peer_link"
}

type peerLinkModel struct {
	Source        types.String `tfsdk:"source"`
	Target        types.String `tfsdk:"target"`
	Access        types.String `tfsdk:"access"`
	ExpectedLabel types.String `tfsdk:"expected_label"`
	ForceRelink   types.Bool   `tfsdk:"force_relink"`
	EnvironmentID types.String `tfsdk:"environment_id"`
	Label         types.String `tfsdk:"label"`
	URLs          types.List   `tfsdk:"urls"`
	LinkedAt      types.String `tfsdk:"linked_at"`
	ExpiresAt     types.String `tfsdk:"expires_at"`
	Status        types.String `tfsdk:"status"`
}

func (r *peerLinkResource) Schema(_ context.Context, _ resource.SchemaRequest, resp *resource.SchemaResponse) {
	replace := stringplanmodifier.RequiresReplace()
	resp.Schema = schema.Schema{
		Description: "One directed T3 peer link: agents on source may work on target with the given access. " +
			"Create mints a one-time pairing code on the target (HTTP) and links from the source (WS). " +
			"Access changes and force_relink replace the link (unlink + fresh pairing).",
		Attributes: map[string]schema.Attribute{
			"source": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Environment key where the link lives (outbound side).",
			},
			"target": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Environment key the link points at.",
			},
			"access": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Broadest runtime mode granted: read-only, approval-required, auto-accept-edits, auto, full-access.",
				Validators:  []validator.String{accessValidator{}},
			},
			"expected_label": schema.StringAttribute{
				Optional: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Fail the link unless the target reports this environment label.",
			},
			"force_relink": schema.BoolAttribute{
				Optional: true, Computed: true, Default: booldefault.StaticBool(false),
				PlanModifiers: []planmodifier.Bool{boolplanmodifier.RequiresReplace()},
				Description:   "Flip to true (or toggle) to unlink and re-link with a fresh pairing code.",
			},
			"environment_id": schema.StringAttribute{Computed: true},
			"label":          schema.StringAttribute{Computed: true},
			"urls":           schema.ListAttribute{Computed: true, ElementType: types.StringType},
			"linked_at":      schema.StringAttribute{Computed: true},
			"expires_at":     schema.StringAttribute{Computed: true},
			"status":         schema.StringAttribute{Computed: true},
		},
	}
}

type accessValidator struct{}

func (v accessValidator) Description(_ context.Context) string { return "one of the T3 access levels" }
func (v accessValidator) MarkdownDescription(ctx context.Context) string {
	return v.Description(ctx)
}
func (v accessValidator) ValidateString(ctx context.Context, req validator.StringRequest, resp *validator.StringResponse) {
	if req.ConfigValue.IsNull() || req.ConfigValue.IsUnknown() {
		return
	}
	if !slices.Contains(accessLevels, req.ConfigValue.ValueString()) {
		resp.Diagnostics.AddAttributeError(req.Path, "Invalid access",
			fmt.Sprintf("%q is not one of %v", req.ConfigValue.ValueString(), accessLevels))
	}
}

func (r *peerLinkResource) Configure(_ context.Context, req resource.ConfigureRequest, resp *resource.ConfigureResponse) {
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

func (r *peerLinkResource) env(key string) (*client, error) {
	c, ok := r.clients[key]
	if !ok {
		return nil, fmt.Errorf("environment %q not in provider environments", key)
	}
	return c, nil
}

func (r *peerLinkResource) Create(ctx context.Context, req resource.CreateRequest, resp *resource.CreateResponse) {
	var plan peerLinkModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	if resp.Diagnostics.HasError() {
		return
	}
	source, err := r.env(plan.Source.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown source", err.Error())
		return
	}
	target, err := r.env(plan.Target.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown target", err.Error())
		return
	}
	access := plan.Access.ValueString()
	// The link points at the target's PEER address; API calls (mint here,
	// list/link on the source) go to each server's own api_url.
	targetURL := target.peerURL

	// Adopt an existing unexpired same-access link instead of double-linking
	// (the old reconciler's idempotent skip). A replacement always arrives
	// here after Delete removed the old link.
	links, err := source.list(ctx)
	if err != nil {
		resp.Diagnostics.AddError("List failed", err.Error())
		return
	}
	for _, l := range links {
		if slices.Contains(l.URLs, targetURL) && l.Access == access && l.Status != "expired" {
			tflog.Info(ctx, "adopting existing peer link", map[string]any{"id": l.EnvironmentID})
			r.setState(ctx, &plan, l, &resp.Diagnostics)
			resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
			return
		}
	}

	label := plan.ExpectedLabel.ValueString()
	if label == "" {
		label = plan.Source.ValueString()
	}
	mint, err := target.mint(ctx, access, label)
	if err != nil {
		resp.Diagnostics.AddError("Mint failed on target", err.Error())
		return
	}
	linked, err := source.link(ctx, targetURL, mint.Credential, access, plan.ExpectedLabel.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Link failed on source", err.Error())
		return
	}
	r.setState(ctx, &plan, linked, &resp.Diagnostics)
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *peerLinkResource) Read(ctx context.Context, req resource.ReadRequest, resp *resource.ReadResponse) {
	var state peerLinkModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	source, err := r.env(state.Source.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown source", err.Error())
		return
	}
	links, err := source.list(ctx)
	if err != nil {
		resp.Diagnostics.AddError("List failed", err.Error())
		return
	}
	for _, l := range links {
		if l.EnvironmentID == state.EnvironmentID.ValueString() {
			// Access drift surfaces as a replace (T3 cannot edit in place).
			state.Access = types.StringValue(l.Access)
			r.setState(ctx, &state, l, &resp.Diagnostics)
			resp.Diagnostics.Append(resp.State.Set(ctx, &state)...)
			return
		}
	}
	resp.State.RemoveResource(ctx)
}

func (r *peerLinkResource) Update(ctx context.Context, req resource.UpdateRequest, resp *resource.UpdateResponse) {
	// Every configurable attribute requires replacement; nothing to do.
	var plan peerLinkModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *peerLinkResource) Delete(ctx context.Context, req resource.DeleteRequest, resp *resource.DeleteResponse) {
	var state peerLinkModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	source, err := r.env(state.Source.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown source", err.Error())
		return
	}
	out, err := source.unlink(ctx, state.EnvironmentID.ValueString())
	if err != nil {
		// A down source must not block the destroy (old on_failure=continue).
		tflog.Warn(ctx, "unlink failed; removing from state anyway", map[string]any{"err": err.Error()})
		return
	}
	if !out.EndedThere {
		tflog.Warn(ctx, "peer did not answer; revoke it there under Sharing & access", nil)
	}
}

func (r *peerLinkResource) setState(ctx context.Context, m *peerLinkModel, l peerLink, diags *diag.Diagnostics) {
	m.EnvironmentID = types.StringValue(l.EnvironmentID)
	m.Label = types.StringValue(l.Label)
	urls, d := types.ListValueFrom(ctx, types.StringType, l.URLs)
	diags.Append(d...)
	m.URLs = urls
	m.LinkedAt = types.StringValue(l.LinkedAt)
	m.ExpiresAt = types.StringValue(l.ExpiresAt)
	status := l.Status
	if status == "" {
		status = "reachable"
		if t, err := time.Parse(time.RFC3339, l.ExpiresAt); err == nil && time.Now().After(t) {
			status = "expired"
		}
	}
	m.Status = types.StringValue(status)
}
