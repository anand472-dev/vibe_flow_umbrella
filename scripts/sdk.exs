# Builds one API site for the whole umbrella into docs/sdk: one index page, and the module pages of
# every app, grouped by app in the sidebar. It runs the ex_doc executable once, on a folder that holds
# the compiled beam files of all apps, so compile first: `MIX_ENV=dev mix compile`, or run `just sdk`,
# which does both.
#
# Run from the repository root with `elixir scripts/sdk.exs`. It needs ex_doc on PATH, installed
# with `mix escript.install hex ex_doc`. Nothing here is a Unix shell, so it runs the same way on
# every platform Elixir runs on.

env = System.get_env("MIX_ENV", "dev")
root = File.cwd!()
out = Path.join(root, "docs/sdk")
build = Path.join(root, "_build/#{env}/sdk")

exe =
  System.find_executable("ex_doc") ||
    System.find_executable("ex_doc.bat") ||
    raise "ex_doc is not on PATH. Install it with: mix escript.install hex ex_doc"

apps =
  Path.join(root, "apps/*/mix.exs")
  |> Path.wildcard()
  |> Enum.map(&Path.dirname/1)
  |> Enum.sort()

if apps == [], do: raise("no apps under apps/ in #{root}")

version =
  Regex.run(~r/version: "([^"]+)"/, File.read!(Path.join(root, "mix.exs")))
  |> List.last()

# The combined folder and the generated site are rebuilt from scratch on every run.
File.rm_rf!(build)
File.mkdir_p!(build)
File.rm_rf!(out)
File.mkdir_p!(out)

# Copy the beams of every app into the combined folder, and keep the module names per app for the
# sidebar groups.
modules_by_app =
  for app_dir <- apps do
    app = Path.basename(app_dir)
    ebin = Path.join(root, "_build/#{env}/lib/#{app}/ebin")

    unless File.dir?(ebin),
      do: raise("#{ebin} is missing: compile the umbrella with MIX_ENV=#{env} first")

    beams = Path.wildcard(Path.join(ebin, "*.beam"))
    Enum.each(beams, &File.cp!(&1, Path.join(build, Path.basename(&1))))

    modules =
      beams
      |> Enum.map(&(Path.basename(&1, ".beam") |> String.replace_prefix("Elixir.", "")))
      |> Enum.sort()

    {app, modules}
  end

# ex_doc needs a .app file in the folder, and it documents the modules that file lists. So the file
# lists every module of every app, as one application named vf.
all_modules = for {_app, modules} <- modules_by_app, module <- modules, do: module

module_terms = Enum.map_join(all_modules, ", ", fn module -> "'" <> module <> "'" end)

app_term =
  "{application, vf, [{vsn, \"" <> version <> "\"}, {description, \"vf\"}, " <>
    "{modules, [" <> module_terms <> "]}, {registered, []}, {applications, []}]}.\n"

File.write!(Path.join(build, "vf.app"), app_term)

# ex_doc reads the sidebar groups from a config file: one group per app, holding its modules.
groups =
  for {app, modules} <- modules_by_app, modules != [] do
    names = Enum.map_join(modules, ", ", &String.replace_prefix(&1, "Elixir.", ""))
    "    #{app}: [#{names}]"
  end

config_path = Path.join(build, "docs.exs")

File.write!(config_path, """
[
  groups_for_modules: [
#{Enum.join(groups, ",\n")}
  ]
]
""")

args = ["vf", version, build, "--output", out, "--formatter", "html", "--config", config_path]

case System.cmd(exe, args, stderr_to_stdout: true) do
  {_output, 0} ->
    modules = Enum.sum(for {_app, mods} <- modules_by_app, do: length(mods))
    IO.puts("wrote docs/sdk: #{length(apps)} apps, #{modules} modules, one index.html")

  {output, code} ->
    raise "ex_doc failed (exit #{code}):\n#{output}"
end
