defmodule Vf.Transport.Exec do
  @moduledoc """
  The live transporter adapter, which runs the external transporter as a child process
  (vf_interface §10.4, C21). It is a stub in this build (ADR-E11): `send/2` refuses every
  batch as not available, so nothing is started and nothing is acknowledged.
  """

  @behaviour Vf.Transport

  @doc "Returns the adapter's name."
  @impl true
  def name(_transporter), do: "exec"

  @doc "Refuses the batch: the live transporter is not built in this build."
  @impl true
  def send(_transporter, _items),
    do: {:error, {:not_available, "the live transporter is not built in this build"}}
end
