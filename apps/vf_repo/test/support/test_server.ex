defmodule Vf.Forge.TestServer do
  @moduledoc """
  A local HTTP/1.1 server for the api tests. It answers each request with the next scripted
  response, and it records the method, the path and the authorization header of every
  request. A response is `{status, body}`, `{status, body, headers}`, or
  `{:delay, ms, response}`, which holds the answer back for `ms` milliseconds.
  """

  @doc "Starts the server with a script of responses. Returns its base URL and a handle for `requests/1`."
  @spec start([term()]) :: {String.t(), pid()}
  def start(script) do
    parent = self()
    {:ok, agent} = Agent.start_link(fn -> %{script: script, requests: []} end)

    {:ok, _pid} =
      Task.start_link(fn ->
        {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
        {:ok, port} = :inet.port(listen)
        send(parent, {:listening, port})
        accept(listen, agent)
      end)

    receive do
      {:listening, port} -> {"http://127.0.0.1:#{port}", agent}
    after
      5_000 -> raise "the test server did not start"
    end
  end

  @doc "Returns the requests received so far, as `{method, path, authorization}` in order."
  @spec requests(pid()) :: [{String.t(), String.t(), String.t() | nil}]
  def requests(agent), do: Agent.get(agent, &Enum.reverse(&1.requests))

  defp accept(listen, agent) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        serve(socket, agent)
        accept(listen, agent)

      {:error, _reason} ->
        :ok
    end
  end

  defp serve(socket, agent) do
    {method, path, auth} = socket |> read_head("") |> parse()
    {status, body, headers, delay} = next_response(agent, method, path, auth)
    if delay > 0, do: Process.sleep(delay)
    :gen_tcp.send(socket, response(status, body, headers))
    :gen_tcp.close(socket)
  end

  defp read_head(socket, acc) do
    if String.contains?(acc, "\r\n\r\n") do
      acc
    else
      case :gen_tcp.recv(socket, 0, 5_000) do
        {:ok, data} -> read_head(socket, acc <> data)
        {:error, _reason} -> acc
      end
    end
  end

  defp parse(head) do
    [request_line | header_lines] = String.split(head, "\r\n")
    [method, path | _rest] = String.split(request_line, " ")

    {method, path, authorization(header_lines)}
  end

  defp authorization(header_lines), do: Enum.find_value(header_lines, &authorization_value/1)

  defp authorization_value(line) do
    case String.split(line, ":", parts: 2) do
      [name, value] -> if String.downcase(name) == "authorization", do: String.trim(value)
      _other -> nil
    end
  end

  defp next_response(agent, method, path, auth) do
    Agent.get_and_update(agent, fn state ->
      {response, script} =
        case state.script do
          [next | rest] -> {next, rest}
          [] -> {{500, "no scripted response"}, []}
        end

      {normalize(response), %{state | script: script, requests: [{method, path, auth} | state.requests]}}
    end)
  end

  defp normalize({:delay, ms, response}) do
    {status, body, headers, _no_delay} = normalize(response)
    {status, body, headers, ms}
  end

  defp normalize({status, body}), do: {status, body, [], 0}
  defp normalize({status, body, headers}), do: {status, body, headers, 0}

  defp response(status, body, headers) do
    extra = Enum.map_join(headers, "", fn {name, value} -> "#{name}: #{value}\r\n" end)

    "HTTP/1.1 #{status} #{reason(status)}\r\n#{extra}content-length: #{byte_size(body)}\r\n" <>
      "connection: close\r\n\r\n#{body}"
  end

  defp reason(status) when status < 300, do: "OK"
  defp reason(_status), do: "Status"
end
