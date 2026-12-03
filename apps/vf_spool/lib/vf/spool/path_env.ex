defmodule Vf.Spool.PathEnv do
  @moduledoc """
  The environment inputs that place the state directory (C04, ARCHITECTURE §7). The caller reads
  the process environment once and passes the values in, so the lookup is a pure function and a test
  can give any environment without touching its own.

  The lookup order is the decision recorded for wave 2 (Q4):

    * Unix: `vf_state_dir` (`VF_STATE_DIR`), then `xdg_state_home` + `/vf`, then `home` +
      `/.local/state/vf`.
    * Windows: `vf_state_dir`, then `local_app_data` + `\\vf`, then `home` + `/.local/state/vf`.
  """

  defstruct [:xdg_state_home, :local_app_data, :home, :vf_state_dir]

  @type t :: %__MODULE__{
          xdg_state_home: Path.t() | nil,
          local_app_data: Path.t() | nil,
          home: Path.t() | nil,
          vf_state_dir: Path.t() | nil
        }

  @type os :: :unix | :windows

  @doc "The state directory for `env` on `os`, or `:error` when no input names one."
  @spec fetch_state_dir(t(), os()) :: {:ok, Path.t()} | :error
  def fetch_state_dir(%__MODULE__{vf_state_dir: dir}, _os) when is_binary(dir), do: {:ok, dir}

  def fetch_state_dir(%__MODULE__{xdg_state_home: xdg}, :unix) when is_binary(xdg),
    do: {:ok, Path.join(xdg, "vf")}

  def fetch_state_dir(%__MODULE__{local_app_data: local}, :windows) when is_binary(local),
    do: {:ok, Path.join(local, "vf")}

  def fetch_state_dir(%__MODULE__{home: home}, _os) when is_binary(home),
    do: {:ok, Path.join([home, ".local", "state", "vf"])}

  def fetch_state_dir(%__MODULE__{}, _os), do: :error

  @doc "The state directory for `env` on `os`. Raises when no input names one."
  @spec state_dir(t(), os()) :: Path.t()
  def state_dir(%__MODULE__{} = env, os) do
    case fetch_state_dir(env, os) do
      {:ok, dir} ->
        dir

      :error ->
        raise ArgumentError, "no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME"
    end
  end
end
