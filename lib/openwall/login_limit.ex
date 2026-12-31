defmodule Openwall.LoginLimit do
  @moduledoc "Counts wrong passwords per address: ten in a quarter of an hour, then a pause."
  use GenServer

  @max 10
  @window 15 * 60 * 1000

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Takes one attempt. Asked before the password is looked at, so parallel guesses count too."
  def take(address), do: GenServer.call(__MODULE__, {:take, address})

  @doc "A right password clears the count."
  def clear(address), do: GenServer.call(__MODULE__, {:clear, address})

  @impl true
  def init(_), do: {:ok, %{}}

  @impl true
  def handle_call({:take, address}, _from, seen) do
    now = System.monotonic_time(:millisecond)

    seen =
      for {a, times} <- seen,
          kept = Enum.filter(times, &(now - &1 < @window)),
          kept != [],
          into: %{} do
        {a, kept}
      end

    times = Map.get(seen, address, [])

    if length(times) >= @max,
      do: {:reply, :blocked, seen},
      else: {:reply, :ok, Map.put(seen, address, [now | times])}
  end

  def handle_call({:clear, address}, _from, seen), do: {:reply, :ok, Map.delete(seen, address)}
end
