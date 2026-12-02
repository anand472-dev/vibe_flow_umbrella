defmodule Vf.Config.SizeExcludeTest do
  use ExUnit.Case, async: true

  alias Vf.Config.SizeExclude

  test "a matching pattern excludes the file" do
    assert SizeExclude.excluded?(["\\.md$"], "docs/guide.md")
    refute SizeExclude.excluded?(["\\.md$"], "lib/app.ex")
  end

  test "P-15: the last matching pattern wins, and ! re-includes" do
    assert SizeExclude.excluded?(["\\.md$", "!README\\.md$"], "x.md") == true
    assert SizeExclude.excluded?(["\\.md$", "!README\\.md$"], "README.md") == false
    assert SizeExclude.excluded?(["!README\\.md$", "\\.md$"], "README.md") == true
  end

  test "no patterns excludes nothing" do
    refute SizeExclude.excluded?([], "anything")
  end
end
