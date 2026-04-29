defmodule SymphonyElixirWeb.DashboardLive do
  @moduledoc """
  Live observability dashboard for Symphony.
  """

  use Phoenix.LiveView, layout: {SymphonyElixirWeb.Layouts, :app}

  alias SymphonyElixirWeb.{Endpoint, ObservabilityPubSub, Presenter}
  @runtime_tick_ms 1_000

  @impl true
  def mount(params, _session, socket) do
    selected_issue_identifier = Map.get(params, "issue_identifier")

    socket =
      socket
      |> assign(:selected_issue_identifier, selected_issue_identifier)
      |> assign_observability(selected_issue_identifier)
      |> assign(:now, DateTime.utc_now())

    if connected?(socket) do
      :ok = ObservabilityPubSub.subscribe()
      schedule_runtime_tick()
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    selected_issue_identifier = Map.get(params, "issue_identifier")

    {:noreply,
     socket
     |> assign(:selected_issue_identifier, selected_issue_identifier)
     |> assign(:agent_payload, load_agent_payload(selected_issue_identifier))}
  end

  @impl true
  def handle_info(:runtime_tick, socket) do
    schedule_runtime_tick()
    {:noreply, assign(socket, :now, DateTime.utc_now())}
  end

  @impl true
  def handle_info(:observability_updated, socket) do
    {:noreply,
     socket
     |> assign_observability(socket.assigns[:selected_issue_identifier])
     |> assign(:now, DateTime.utc_now())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section class="dashboard-shell">
      <header class="hero-card">
        <div class="hero-grid">
          <div>
            <p class="eyebrow">
              Symphony Observability
            </p>
            <h1 class="hero-title">
              Operations Dashboard
            </h1>
            <p class="hero-copy">
              Current state, retry pressure, token usage, and orchestration health for the active Symphony runtime.
            </p>
          </div>

          <div class="status-stack">
            <span class="status-badge status-badge-live">
              <span class="status-badge-dot"></span>
              Live
            </span>
            <span class="status-badge status-badge-offline">
              <span class="status-badge-dot"></span>
              Offline
            </span>
          </div>
        </div>
      </header>

      <%= if @payload[:error] do %>
        <section class="error-card">
          <h2 class="error-title">
            Snapshot unavailable
          </h2>
          <p class="error-copy">
            <strong><%= @payload.error.code %>:</strong> <%= @payload.error.message %>
          </p>
        </section>
      <% else %>
        <.agent_history_panel
          :if={@selected_issue_identifier}
          agent_payload={@agent_payload}
          issue_identifier={@selected_issue_identifier}
          now={@now}
        />

        <section class="metric-grid">
          <article class="metric-card">
            <p class="metric-label">Running</p>
            <p class="metric-value numeric"><%= @payload.counts.running %></p>
            <p class="metric-detail">Active issue sessions in the current runtime.</p>
          </article>

          <article class="metric-card">
            <p class="metric-label">Retrying</p>
            <p class="metric-value numeric"><%= @payload.counts.retrying %></p>
            <p class="metric-detail">Issues waiting for the next retry window.</p>
          </article>

          <article class="metric-card">
            <p class="metric-label">Total tokens</p>
            <p class="metric-value numeric"><%= format_int(@payload.codex_totals.total_tokens) %></p>
            <p class="metric-detail numeric">
              In <%= format_int(@payload.codex_totals.input_tokens) %> / Out <%= format_int(@payload.codex_totals.output_tokens) %>
            </p>
          </article>

          <article class="metric-card">
            <p class="metric-label">Runtime</p>
            <p class="metric-value numeric"><%= format_runtime_seconds(total_runtime_seconds(@payload, @now)) %></p>
            <p class="metric-detail">Total Codex runtime across completed and active sessions.</p>
          </article>
        </section>

        <section class="section-card">
          <div class="section-header">
            <div>
              <h2 class="section-title">Rate limits</h2>
              <p class="section-copy">Latest upstream rate-limit snapshot, when available.</p>
            </div>
          </div>

          <pre class="code-panel"><%= pretty_value(@payload.rate_limits) %></pre>
        </section>

        <section class="section-card">
          <div class="section-header">
            <div>
              <h2 class="section-title">Running sessions</h2>
              <p class="section-copy">Active issues, last known agent activity, and token usage.</p>
            </div>
          </div>

          <%= if @payload.running == [] do %>
            <p class="empty-state">No active sessions.</p>
          <% else %>
            <div class="table-wrap">
              <table class="data-table data-table-running">
                <colgroup>
                  <col style="width: 12rem;" />
                  <col style="width: 8rem;" />
                  <col style="width: 7.5rem;" />
                  <col style="width: 8.5rem;" />
                  <col />
                  <col style="width: 10rem;" />
                </colgroup>
                <thead>
                  <tr>
                    <th>Issue</th>
                    <th>State</th>
                    <th>Session</th>
                    <th>Runtime / turns</th>
                    <th>Codex update</th>
                    <th>Tokens</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={entry <- @payload.running}>
                    <td>
                      <div class="issue-stack">
                        <span class="issue-id"><%= entry.issue_identifier %></span>
                        <span class="issue-link-row">
                          <a class="issue-link" href={"/agents/#{entry.issue_identifier}"}>History</a>
                          <a class="issue-link" href={"/api/v1/#{entry.issue_identifier}"}>JSON</a>
                        </span>
                      </div>
                    </td>
                    <td>
                      <span class={state_badge_class(entry.state)}>
                        <%= entry.state %>
                      </span>
                    </td>
                    <td>
                      <div class="session-stack">
                        <%= if entry.session_id do %>
                          <button
                            type="button"
                            class="subtle-button"
                            data-label="Copy ID"
                            data-copy={entry.session_id}
                            onclick="navigator.clipboard.writeText(this.dataset.copy); this.textContent = 'Copied'; clearTimeout(this._copyTimer); this._copyTimer = setTimeout(() => { this.textContent = this.dataset.label }, 1200);"
                          >
                            Copy ID
                          </button>
                        <% else %>
                          <span class="muted">n/a</span>
                        <% end %>
                      </div>
                    </td>
                    <td class="numeric"><%= format_runtime_and_turns(entry.started_at, entry.turn_count, @now) %></td>
                    <td>
                      <div class="detail-stack">
                        <span
                          class="event-text"
                          title={entry.last_message || to_string(entry.last_event || "n/a")}
                        ><%= entry.last_message || to_string(entry.last_event || "n/a") %></span>
                        <span class="muted event-meta">
                          <%= entry.last_event || "n/a" %>
                          <%= if entry.last_event_at do %>
                            · <span class="mono numeric"><%= entry.last_event_at %></span>
                          <% end %>
                        </span>
                      </div>
                    </td>
                    <td>
                      <div class="token-stack numeric">
                        <span>Total: <%= format_int(entry.tokens.total_tokens) %></span>
                        <span class="muted">In <%= format_int(entry.tokens.input_tokens) %> / Out <%= format_int(entry.tokens.output_tokens) %></span>
                      </div>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          <% end %>
        </section>

        <section class="section-card">
          <div class="section-header">
            <div>
              <h2 class="section-title">Retry queue</h2>
              <p class="section-copy">Issues waiting for the next retry window.</p>
            </div>
          </div>

          <%= if @payload.retrying == [] do %>
            <p class="empty-state">No issues are currently backing off.</p>
          <% else %>
            <div class="table-wrap">
              <table class="data-table" style="min-width: 680px;">
                <thead>
                  <tr>
                    <th>Issue</th>
                    <th>Attempt</th>
                    <th>Due at</th>
                    <th>Error</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={entry <- @payload.retrying}>
                    <td>
                      <div class="issue-stack">
                        <span class="issue-id"><%= entry.issue_identifier %></span>
                        <a class="issue-link" href={"/api/v1/#{entry.issue_identifier}"}>JSON details</a>
                      </div>
                    </td>
                    <td><%= entry.attempt %></td>
                    <td class="mono"><%= entry.due_at || "n/a" %></td>
                    <td><%= entry.error || "n/a" %></td>
                  </tr>
                </tbody>
              </table>
            </div>
          <% end %>
        </section>
      <% end %>
    </section>
    """
  end

  defp agent_history_panel(assigns) do
    assigns =
      assigns
      |> assign(:agent_error, agent_error(assigns.agent_payload))
      |> assign(:events, agent_history_events(assigns.agent_payload))
      |> assign(:agent_status, agent_status(assigns.agent_payload))
      |> assign(:agent_session_id, agent_session_id(assigns.agent_payload))
      |> assign(:agent_runtime, agent_runtime(assigns.agent_payload, assigns.now))
      |> assign(:agent_turns, agent_turns(assigns.agent_payload))
      |> assign(:agent_tokens, agent_tokens(assigns.agent_payload))
      |> assign(:agent_workspace, agent_workspace(assigns.agent_payload))

    ~H"""
    <section class="section-card agent-history-card" id="agent-history">
      <div class="section-header agent-history-header">
        <div>
          <a class="issue-link back-link" href="/">All sessions</a>
          <h2 class="section-title">Agent history</h2>
          <p class="section-copy">
            <span class="issue-id"><%= @issue_identifier %></span>
            <span class="muted">·</span>
            <%= @agent_status %>
          </p>
        </div>

        <a class="subtle-link" href={"/api/v1/#{@issue_identifier}"}>JSON</a>
      </div>

      <%= cond do %>
        <% @agent_error -> %>
          <p class="empty-state"><%= @agent_error.message %></p>
        <% true -> %>
          <div class="agent-summary-grid">
            <div class="agent-summary-item">
              <span>Session</span>
              <strong class="mono"><%= @agent_session_id %></strong>
            </div>
            <div class="agent-summary-item">
              <span>Runtime</span>
              <strong class="numeric"><%= @agent_runtime %></strong>
            </div>
            <div class="agent-summary-item">
              <span>Turns</span>
              <strong class="numeric"><%= @agent_turns %></strong>
            </div>
            <div class="agent-summary-item">
              <span>Tokens</span>
              <strong class="numeric"><%= @agent_tokens %></strong>
            </div>
          </div>

          <p class="agent-workspace mono"><%= @agent_workspace %></p>

          <%= if @events == [] do %>
            <p class="empty-state">No Codex events have been captured for this agent yet.</p>
          <% else %>
            <ol class="event-timeline">
              <li :for={event <- @events} class={"event-timeline-item " <> event_category_class(event)}>
                <div class="event-timeline-marker"></div>
                <div class="event-timeline-content">
                  <div class="event-timeline-row">
                    <span class="event-kind"><%= event_category(event) %></span>
                    <span class="event-time mono numeric"><%= event_time(event) %></span>
                  </div>
                  <p class="event-message"><%= event_message(event) %></p>
                  <p class="event-name mono"><%= event_name(event) %></p>
                </div>
              </li>
            </ol>
          <% end %>
      <% end %>
    </section>
    """
  end

  defp assign_observability(socket, selected_issue_identifier) do
    socket
    |> assign(:payload, load_payload())
    |> assign(:agent_payload, load_agent_payload(selected_issue_identifier))
  end

  defp load_payload do
    Presenter.state_payload(orchestrator(), snapshot_timeout_ms())
  end

  defp load_agent_payload(nil), do: nil

  defp load_agent_payload(issue_identifier) when is_binary(issue_identifier) do
    case Presenter.issue_payload(issue_identifier, orchestrator(), snapshot_timeout_ms()) do
      {:ok, payload} ->
        payload

      {:error, :issue_not_found} ->
        %{error: %{code: "issue_not_found", message: "Agent not found"}}
    end
  end

  defp orchestrator do
    Endpoint.config(:orchestrator) || SymphonyElixir.Orchestrator
  end

  defp snapshot_timeout_ms do
    Endpoint.config(:snapshot_timeout_ms) || 15_000
  end

  defp agent_error(%{error: error}) when is_map(error), do: error
  defp agent_error(_agent_payload), do: nil

  defp agent_history_events(%{recent_events: events}) when is_list(events), do: events
  defp agent_history_events(_agent_payload), do: []

  defp agent_status(%{status: status}) when is_binary(status), do: status
  defp agent_status(%{running: %{state: state}}) when is_binary(state), do: state
  defp agent_status(_agent_payload), do: "unknown"

  defp agent_session_id(agent_payload) do
    case running_value(agent_payload, :session_id) do
      session_id when is_binary(session_id) and session_id != "" -> session_id
      _ -> "n/a"
    end
  end

  defp agent_runtime(agent_payload, now) do
    agent_payload
    |> running_value(:started_at)
    |> runtime_seconds_from_started_at(now)
    |> format_runtime_seconds()
  end

  defp agent_turns(agent_payload) do
    case running_value(agent_payload, :turn_count) do
      turns when is_integer(turns) -> Integer.to_string(turns)
      _ -> "0"
    end
  end

  defp agent_tokens(agent_payload) do
    case running_value(agent_payload, :tokens) do
      %{total_tokens: total_tokens} -> format_int(total_tokens)
      %{"total_tokens" => total_tokens} -> format_int(total_tokens)
      _ -> "n/a"
    end
  end

  defp agent_workspace(%{workspace: %{path: path}}) when is_binary(path), do: path
  defp agent_workspace(%{"workspace" => %{"path" => path}}) when is_binary(path), do: path
  defp agent_workspace(_agent_payload), do: "n/a"

  defp running_value(%{running: running}, key) when is_map(running) do
    Map.get(running, key) || Map.get(running, Atom.to_string(key))
  end

  defp running_value(%{"running" => running}, key) when is_map(running) do
    Map.get(running, key) || Map.get(running, Atom.to_string(key))
  end

  defp running_value(_agent_payload, _key), do: nil

  defp event_category(event) do
    content =
      [event_name(event), event_message(event)]
      |> Enum.join(" ")
      |> String.downcase()

    cond do
      String.contains?(content, ["reasoning", "thinking"]) -> "Reasoning"
      String.contains?(content, ["agent message", "message content", "assistant message"]) -> "Message"
      String.contains?(content, "command") -> "Command"
      String.contains?(content, ["tool", "mcp"]) -> "Tool"
      String.contains?(content, "token") -> "Tokens"
      String.contains?(content, ["turn", "session", "task"]) -> "Turn"
      true -> "Event"
    end
  end

  defp event_category_class(event) do
    event
    |> event_category()
    |> String.downcase()
    |> then(&"event-category-#{&1}")
  end

  defp event_time(event), do: event_text(event_value(event, :at))
  defp event_name(event), do: event_text(event_value(event, :event))
  defp event_message(event), do: event_text(event_value(event, :message))

  defp event_value(event, key) when is_map(event) do
    Map.get(event, key) || Map.get(event, Atom.to_string(key))
  end

  defp event_value(_event, _key), do: nil

  defp event_text(nil), do: "n/a"
  defp event_text(value) when is_atom(value), do: Atom.to_string(value)
  defp event_text(value), do: to_string(value)

  defp completed_runtime_seconds(payload) do
    payload.codex_totals.seconds_running || 0
  end

  defp total_runtime_seconds(payload, now) do
    completed_runtime_seconds(payload) +
      Enum.reduce(payload.running, 0, fn entry, total ->
        total + runtime_seconds_from_started_at(entry.started_at, now)
      end)
  end

  defp format_runtime_and_turns(started_at, turn_count, now) when is_integer(turn_count) and turn_count > 0 do
    "#{format_runtime_seconds(runtime_seconds_from_started_at(started_at, now))} / #{turn_count}"
  end

  defp format_runtime_and_turns(started_at, _turn_count, now),
    do: format_runtime_seconds(runtime_seconds_from_started_at(started_at, now))

  defp format_runtime_seconds(seconds) when is_number(seconds) do
    whole_seconds = max(trunc(seconds), 0)
    mins = div(whole_seconds, 60)
    secs = rem(whole_seconds, 60)
    "#{mins}m #{secs}s"
  end

  defp runtime_seconds_from_started_at(%DateTime{} = started_at, %DateTime{} = now) do
    DateTime.diff(now, started_at, :second)
  end

  defp runtime_seconds_from_started_at(started_at, %DateTime{} = now) when is_binary(started_at) do
    case DateTime.from_iso8601(started_at) do
      {:ok, parsed, _offset} -> runtime_seconds_from_started_at(parsed, now)
      _ -> 0
    end
  end

  defp runtime_seconds_from_started_at(_started_at, _now), do: 0

  defp format_int(value) when is_integer(value) do
    value
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/.{3}(?=.)/, "\\0,")
    |> String.reverse()
  end

  defp format_int(_value), do: "n/a"

  defp state_badge_class(state) do
    base = "state-badge"
    normalized = state |> to_string() |> String.downcase()

    cond do
      String.contains?(normalized, ["progress", "running", "active"]) -> "#{base} state-badge-active"
      String.contains?(normalized, ["blocked", "error", "failed"]) -> "#{base} state-badge-danger"
      String.contains?(normalized, ["todo", "queued", "pending", "retry"]) -> "#{base} state-badge-warning"
      true -> base
    end
  end

  defp schedule_runtime_tick do
    Process.send_after(self(), :runtime_tick, @runtime_tick_ms)
  end

  defp pretty_value(nil), do: "n/a"
  defp pretty_value(value), do: inspect(value, pretty: true, limit: :infinity)
end
