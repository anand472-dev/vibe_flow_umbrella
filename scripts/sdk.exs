# Builds the API documentation of every app under apps/ into docs/sdk, one folder per app, and writes
# docs/sdk/index.html, which links them. It runs the ex_doc executable on the compiled beam files,
# so compile first: `MIX_ENV=dev mix compile`, or run `just sdk`, which does both.
#
# Run from the repository root with `elixir scripts/sdk.exs`. It needs ex_doc on PATH, installed
# with `mix escript.install hex ex_doc`. Nothing here is a Unix shell, so it runs the same way on
# every platform Elixir runs on.

env = System.get_env("MIX_ENV", "dev")
root = File.cwd!()
out = Path.join(root, "docs/sdk")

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

File.mkdir_p!(out)

for app_dir <- apps do
  app = Path.basename(app_dir)
  version = Regex.run(~r/version: "([^"]+)"/, File.read!(Path.join(app_dir, "mix.exs"))) |> List.last()
  ebin = Path.join(root, "_build/#{env}/lib/#{app}/ebin")

  unless File.dir?(ebin),
    do: raise("#{ebin} is missing: compile the umbrella with MIX_ENV=#{env} first")

  args = [app, version, ebin, "--output", Path.join(out, app), "--formatter", "html"]

  case System.cmd(exe, args, stderr_to_stdout: true) do
    {_output, 0} -> IO.puts("built docs/sdk/#{app}")
    {output, code} -> raise "ex_doc failed for #{app} (exit #{code}):\n#{output}"
  end
end

links =
  for app_dir <- apps do
    app = Path.basename(app_dir)
    ~s(    <li><a href="#{app}/index.html">#{app}</a></li>)
  end

index = """
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>vf API documentation</title>
  </head>
  <body>
    <h1>vf API documentation</h1>
    <p>One page per app. Each page is generated from the module documentation in the app's source.</p>
    <ul>
#{Enum.join(links, "\n")}
    </ul>
  </body>
</html>
"""

File.write!(Path.join(out, "index.html"), index)
IO.puts("wrote docs/sdk/index.html with #{length(apps)} apps")
