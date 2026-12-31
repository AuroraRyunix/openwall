defmodule Openwall.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    socket = Application.get_env(:openwall, :socket)
    # Left behind by the previous run, and then the address counts as taken.
    if socket, do: File.rm(socket)

    children =
      [
        {Phoenix.PubSub, name: Openwall.PubSub},
        {Openwall.Store, Application.fetch_env!(:openwall, :database)},
        Openwall.LoginLimit,
        OpenwallWeb.Endpoint
      ] ++ if(socket, do: [open_socket(socket)], else: [])

    Supervisor.start_link(children, strategy: :rest_for_one, name: Openwall.Supervisor)
  end

  # The proxy is another user. Only containers that mount the folder can reach it.
  defp open_socket(socket),
    do: Supervisor.child_spec({Task, fn -> File.chmod!(socket, 0o666) end}, restart: :transient)
end
