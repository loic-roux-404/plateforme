package provider

import (
	"context"
	"fmt"

	"github.com/hashicorp/go-uuid"
	"github.com/hashicorp/terraform-plugin-framework/diag"
	"github.com/hashicorp/terraform-plugin-framework/resource"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/planmodifier"
	"github.com/hashicorp/terraform-plugin-framework/resource/schema/stringplanmodifier"
	"github.com/hashicorp/terraform-plugin-framework/types"
	"github.com/hashicorp/terraform-plugin-log/tflog"
)

type projectResource struct {
	clients map[string]*client
}

func NewProjectResource() resource.Resource { return &projectResource{} }

func (r *projectResource) Metadata(_ context.Context, req resource.MetadataRequest, resp *resource.MetadataResponse) {
	resp.TypeName = req.ProviderTypeName + "_project"
}

type projectModel struct {
	Environment        types.String `tfsdk:"environment"`
	Title              types.String `tfsdk:"title"`
	WorkspaceRoot      types.String `tfsdk:"workspace_root"`
	Repository         types.String `tfsdk:"repository"`
	RemoteURL          types.String `tfsdk:"remote_url"`
	Protocol           types.String `tfsdk:"protocol"`
	ProjectID          types.String `tfsdk:"project_id"`
	RepositoryIdentity types.String `tfsdk:"repository_identity"`
	CreatedAt          types.String `tfsdk:"created_at"`
	UpdatedAt          types.String `tfsdk:"updated_at"`
}

func (r *projectResource) Schema(_ context.Context, _ resource.SchemaRequest, resp *resource.SchemaResponse) {
	replace := stringplanmodifier.RequiresReplace()
	resp.Schema = schema.Schema{
		Description: "One T3 Code project registration on an environment. Create registers the workspace root " +
			"(creating the folder when missing) and, when repository or remote_url is set, clones through the " +
			"server's source-control integration. An existing project at the same workspace root is adopted. " +
			"Delete unregisters only — the checkout stays on disk.",
		Attributes: map[string]schema.Attribute{
			"environment": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Environment key where the project lives.",
			},
			"title": schema.StringAttribute{
				Required:    true,
				Description: "Project title shown on every device. Updatable in place.",
			},
			"workspace_root": schema.StringAttribute{
				Required: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Absolute path of the project folder on that environment's machine.",
			},
			"repository": schema.StringAttribute{
				Optional: true, PlanModifiers: []planmodifier.String{replace},
				Description: "GitHub repository \"owner/name\" to clone when the workspace holds no checkout yet. " +
					"Uses the server's own GitHub token (t3_github_token). Conflicts with remote_url.",
			},
			"remote_url": schema.StringAttribute{
				Optional: true, PlanModifiers: []planmodifier.String{replace},
				Description: "Plain git URL to clone instead of a GitHub repository (public or local repositories). " +
					"Conflicts with repository.",
			},
			"protocol": schema.StringAttribute{
				Optional: true, Computed: true,
				PlanModifiers: []planmodifier.String{replace},
				Description:   "Clone protocol: auto, ssh or https. Defaults to https — authenticates with the server's GitHub token.",
			},
			"project_id":          schema.StringAttribute{Computed: true},
			"repository_identity": schema.StringAttribute{Computed: true, Description: "owner/name the server detected in the workspace, empty until a checkout is scanned."},
			"created_at":          schema.StringAttribute{Computed: true},
			"updated_at":          schema.StringAttribute{Computed: true},
		},
	}
}

func (r *projectResource) Configure(_ context.Context, req resource.ConfigureRequest, resp *resource.ConfigureResponse) {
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

func (r *projectResource) env(key string) (*client, error) {
	c, ok := r.clients[key]
	if !ok {
		return nil, fmt.Errorf("environment %q not in provider environments", key)
	}
	return c, nil
}

func (r *projectResource) Create(ctx context.Context, req resource.CreateRequest, resp *resource.CreateResponse) {
	var plan projectModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(plan.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	repo := plan.Repository.ValueString()
	remote := plan.RemoteURL.ValueString()
	if repo != "" && remote != "" {
		resp.Diagnostics.AddError("Conflicting clone source", "repository and remote_url are mutually exclusive")
		return
	}
	root := plan.WorkspaceRoot.ValueString()
	// Optional+Computed without a schema default: normalize here so state
	// always holds a concrete protocol.
	protocol := plan.Protocol.ValueString()
	if protocol == "" {
		protocol = "https"
	}
	plan.Protocol = types.StringValue(protocol)

	// Adopt an existing project at the same workspace root instead of
	// double-registering (idempotent re-apply after a partial failure).
	projects, err := c.projects(ctx)
	if err != nil {
		resp.Diagnostics.AddError("Project list failed", err.Error())
		return
	}
	var rec *project
	for i, p := range projects {
		if p.WorkspaceRoot == root {
			rec = &projects[i]
			break
		}
	}
	if rec != nil && repo != "" && rec.RepositoryIdentity != nil && rec.repoName() != repo {
		resp.Diagnostics.AddError("Workspace holds another repository",
			fmt.Sprintf("%s already holds %s, not %s", root, rec.repoName(), repo))
		return
	}
	if rec == nil {
		projectID, err := uuid.GenerateUUID()
		if err != nil {
			resp.Diagnostics.AddError("UUID generation failed", err.Error())
			return
		}
		commandID, err := uuid.GenerateUUID()
		if err != nil {
			resp.Diagnostics.AddError("UUID generation failed", err.Error())
			return
		}
		created, err := c.mutateProject(ctx, map[string]any{
			"type": "project.create", "commandId": commandID, "projectId": projectID,
			"title": plan.Title.ValueString(), "workspaceRoot": root,
			"createWorkspaceRootIfMissing": true,
		})
		if err != nil {
			resp.Diagnostics.AddError("Project create failed", err.Error())
			return
		}
		rec = &created
	}

	// Clone only when a clone source is wanted and the workspace does not
	// already hold it (identity nil = empty or unscanned folder).
	if (repo != "" || remote != "") && (rec.RepositoryIdentity == nil || (repo != "" && rec.repoName() != repo)) {
		if err := c.cloneRepository(ctx, repo, remote, root, plan.Protocol.ValueString()); err != nil {
			resp.Diagnostics.AddError("Clone failed", err.Error())
			return
		}
	}

	r.refresh(ctx, c, &plan, rec.ID, &resp.Diagnostics)
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *projectResource) Read(ctx context.Context, req resource.ReadRequest, resp *resource.ReadResponse) {
	var state projectModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(state.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	projects, err := c.projects(ctx)
	if err != nil {
		resp.Diagnostics.AddError("Project list failed", err.Error())
		return
	}
	for _, p := range projects {
		if p.ID == state.ProjectID.ValueString() {
			setState(&state, p)
			resp.Diagnostics.Append(resp.State.Set(ctx, &state)...)
			return
		}
	}
	resp.State.RemoveResource(ctx)
}

func (r *projectResource) Update(ctx context.Context, req resource.UpdateRequest, resp *resource.UpdateResponse) {
	var plan projectModel
	resp.Diagnostics.Append(req.Plan.Get(ctx, &plan)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(plan.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	commandID, err := uuid.GenerateUUID()
	if err != nil {
		resp.Diagnostics.AddError("UUID generation failed", err.Error())
		return
	}
	updated, err := c.mutateProject(ctx, map[string]any{
		"type": "project.update", "commandId": commandID, "projectId": plan.ProjectID.ValueString(),
		"title": plan.Title.ValueString(),
	})
	if err != nil {
		resp.Diagnostics.AddError("Project update failed", err.Error())
		return
	}
	setState(&plan, updated)
	resp.Diagnostics.Append(resp.State.Set(ctx, &plan)...)
}

func (r *projectResource) Delete(ctx context.Context, req resource.DeleteRequest, resp *resource.DeleteResponse) {
	var state projectModel
	resp.Diagnostics.Append(req.State.Get(ctx, &state)...)
	if resp.Diagnostics.HasError() {
		return
	}
	c, err := r.env(state.Environment.ValueString())
	if err != nil {
		resp.Diagnostics.AddError("Unknown environment", err.Error())
		return
	}
	commandID, err := uuid.GenerateUUID()
	if err != nil {
		resp.Diagnostics.AddError("UUID generation failed", err.Error())
		return
	}
	if _, err := c.mutateProject(ctx, map[string]any{
		"type": "project.delete", "commandId": commandID, "projectId": state.ProjectID.ValueString(),
	}); err != nil {
		// A down server must not block the destroy; the checkout stays on
		// disk either way (project.delete never removes files).
		tflog.Warn(ctx, "project delete failed; removing from state anyway", map[string]any{"err": err.Error()})
	}
}

// refresh re-reads the project record after create/clone so repositoryIdentity
// reflects the finished checkout.
func (r *projectResource) refresh(ctx context.Context, c *client, m *projectModel, id string, diags *diag.Diagnostics) {
	projects, err := c.projects(ctx)
	if err != nil {
		diags.AddError("Project list failed", err.Error())
		return
	}
	for _, p := range projects {
		if p.ID == id {
			setState(m, p)
			return
		}
	}
	diags.AddError("Project vanished after create", id)
}

func setState(m *projectModel, p project) {
	m.ProjectID = types.StringValue(p.ID)
	m.Title = types.StringValue(p.Title)
	m.WorkspaceRoot = types.StringValue(p.WorkspaceRoot)
	m.RepositoryIdentity = types.StringValue(p.repoName())
	m.CreatedAt = types.StringValue(p.CreatedAt)
	m.UpdatedAt = types.StringValue(p.UpdatedAt)
}
