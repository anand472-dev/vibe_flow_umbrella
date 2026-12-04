defmodule Vf.Delivery.SinksTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery.{OTLPFile, TestEvents, TransporterFile}
  alias Vf.TestRepo.Tmp

  import TestEvents, only: [debug: 1, trace: 1, waka: 1]

  setup do
    %{dir: Tmp.dir("vf_delivery_sinks_")}
  end

  defp lines(path), do: String.split(File.read!(path), "\n", trim: true)

  describe "the otlp file sink" do
    test "writes one OTLP line per trace event, and names the sink and its kind" do
      assert OTLPFile.kind(%OTLPFile{}) == "otlp"
      assert OTLPFile.key(%OTLPFile{key: "acme.local"}) == "acme.local"
    end

    test "writes the export of each trace, with its event id, and nothing else", %{dir: dir} do
      path = Path.join(dir, "otlp.ndjson")
      sink = %OTLPFile{key: "acme.local", path: path}
      traces = [trace(1), trace(2)]
      events = [debug(1) | traces] ++ [waka(3)]

      assert :ok = OTLPFile.send(sink, events)

      written = lines(path)
      assert length(written) == 2

      for {line, event} <- Enum.zip(written, traces) do
        assert %{"id" => id, "traces" => traces, "logs" => logs, "metrics" => metrics} =
                 JSON.decode!(line)

        assert id == event.id
        assert traces == event.data |> elem(1) |> Map.fetch!(:traces)
        assert logs == %{"resourceLogs" => []}
        assert metrics == %{"resourceMetrics" => []}
      end
    end

    test "a window with no trace events writes nothing, and succeeds", %{dir: dir} do
      path = Path.join(dir, "otlp.ndjson")

      assert :ok = OTLPFile.send(%OTLPFile{key: "acme.local", path: path}, [debug(1), waka(2)])
      refute File.exists?(path)
    end

    test "a file that cannot be written is an io error", %{dir: dir} do
      File.mkdir_p!(dir)
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "x")

      assert {:error, {:io, _reason}} =
               OTLPFile.send(%OTLPFile{key: "acme.local", path: Path.join(blocker, "o")}, [
                 trace(1)
               ])
    end
  end

  describe "the transporter file sink" do
    test "reports its kind and its key" do
      assert TransporterFile.kind(%TransporterFile{}) == "transporter"
      assert TransporterFile.key(%TransporterFile{key: "acme.waka"}) == "acme.waka"
    end

    test "writes one item per waka event, with the stored heartbeat, the machine and the actor",
         %{
           dir: dir
         } do
      path = Path.join(dir, "waka.ndjson")
      sink = %TransporterFile{key: "acme.waka", path: path}
      events = [waka(1), debug(2), waka(3)]

      assert :ok = TransporterFile.send(sink, events)

      [first, second] = lines(path) |> Enum.map(&JSON.decode!/1)
      [waka_one, waka_three] = Enum.filter(events, &match?(%{data: {:waka, _}}, &1))

      assert first["id"] == waka_one.id <> ":0"
      assert first["seq"] == 0
      assert first["machine"] == "machine-test"

      assert first["actor"] == %{
               "kind" => "ci",
               "interactive" => false,
               "detected_by" => ["env:CI"]
             }

      assert first["heartbeat"]["entity"] == "file-1.ex"
      assert first["heartbeat"]["type"] == "file"
      assert first["heartbeat"]["category"] == "coding"
      assert first["heartbeat"]["plugin"] == "vf/0.5.0"
      assert first["heartbeat"]["vf"] == %{"n" => 1}

      assert second["id"] == waka_three.id <> ":0"
      assert second["heartbeat"]["entity"] == "file-3.ex"
    end

    test "a window with no waka events writes nothing, and succeeds", %{dir: dir} do
      path = Path.join(dir, "waka.ndjson")

      assert :ok =
               TransporterFile.send(%TransporterFile{key: "acme.waka", path: path}, [debug(1)])

      refute File.exists?(path)
    end
  end
end
