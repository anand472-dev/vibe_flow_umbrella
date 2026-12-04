defmodule Vf.Forge.Api do
  @moduledoc """
  The api transport of the forge access (design/vf_repo.md §3): one HTTP request to a
  forge, made with OTP's `:httpc`.

  The token is an argument. It is sent only as an `authorization: Bearer` header, and it
  never appears in an error (F-I3, AD-9). Redirects are not followed. A 5xx answer is
  retried once for an idempotent method only, so a `POST` that the forge completed is never
  sent twice (vf_interface §5.8). Error messages are fixed text and status codes, and a
  response body is never put in one.

  This module returns the status and body of a response, and the adapter maps the status.
  """

  @default_timeout 20_000
  @idempotent [:get, :head, :put, :delete]
  @with_body [:post, :put, :patch]

  @type method :: :get | :head | :put | :post | :patch | :delete
  @type failure :: {:auth | :transport, message :: String.t()}

  @doc """
  Makes one request, with the retry of §3.

  Options:

    * `:token`: the bearer token. A `nil` or empty token sends nothing.
    * `:token_env`: the name of the variable the token comes from. It appears in the
      message for a missing token, and the token itself never does.
    * `:body`: the request body, sent with `POST`, `PUT` and `PATCH`.
    * `:content_type`: the body's content type. The default is `application/json`.
    * `:timeout`: the timeout in milliseconds. The default is 20 000.
  """
  @spec request(method(), String.t(), keyword()) ::
          {:ok, non_neg_integer(), String.t()} | {:error, failure()}
  def request(method, url, opts) when is_binary(url) do
    attempts = if method in @idempotent, do: 2, else: 1
    send_attempts(method, url, opts, attempts)
  end

  @doc """
  Returns the TLS options for a URL. An `https` URL verifies the server certificate against
  the OTP certificate store and checks the host name. Any other URL uses no TLS.
  """
  @spec ssl_options(String.t()) :: keyword()
  def ssl_options("https://" <> _rest) do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end

  def ssl_options(_url), do: []

  defp send_attempts(method, url, opts, attempts_left) do
    case send_once(method, url, opts) do
      {:error, {:server_error, _status}} when attempts_left > 1 ->
        send_attempts(method, url, opts, attempts_left - 1)

      {:error, {:server_error, status}} ->
        {:error, {:transport, "the forge answered #{status}"}}

      result ->
        result
    end
  end

  defp send_once(method, url, opts) do
    case Keyword.get(opts, :token) do
      token when is_binary(token) and token != "" -> exchange(method, url, token, opts)
      _missing -> {:error, {:auth, "no forge token: set #{Keyword.fetch!(opts, :token_env)}"}}
    end
  end

  defp exchange(method, url, token, opts) do
    timeout = Keyword.get(opts, :timeout, @default_timeout)

    headers = [
      {~c"authorization", ~c"Bearer " ++ String.to_charlist(token)},
      {~c"accept", ~c"application/json"},
      # GitHub refuses a request with no User-Agent (403), so every request names the client.
      {~c"user-agent", ~c"vf"}
    ]

    http_opts = [timeout: timeout, autoredirect: false, ssl: ssl_options(url)]

    case :httpc.request(method, request(method, url, headers, opts), http_opts,
           body_format: :binary
         ) do
      {:ok, {{_version, status, _reason}, _headers, body}} -> classify(status, body)
      {:error, :timeout} -> {:error, {:transport, "the request timed out"}}
      {:error, _reason} -> {:error, {:transport, "the request could not be made"}}
    end
  end

  defp request(method, url, headers, opts) when method in @with_body do
    content_type = String.to_charlist(Keyword.get(opts, :content_type, "application/json"))
    {String.to_charlist(url), headers, content_type, Keyword.get(opts, :body, "")}
  end

  defp request(_method, url, headers, _opts), do: {String.to_charlist(url), headers}

  defp classify(status, _body) when status in [401, 403] do
    {:error, {:auth, "the forge refused the token"}}
  end

  defp classify(status, _body) when status in 300..399 do
    {:error, {:transport, "the forge redirected the request, and redirects are not followed"}}
  end

  defp classify(status, _body) when status >= 500, do: {:error, {:server_error, status}}
  defp classify(status, body), do: {:ok, status, body}
end
