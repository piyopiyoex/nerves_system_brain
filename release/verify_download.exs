# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
defmodule Mix.Tasks.Nerves.Artifact.Rehearse do
  use Mix.Task

  @moduledoc false
  @repo "piyopiyoex/nerves_system_brain"

  def run([root]) do
    {:ok, _} = Application.ensure_all_started(:inets)
    root = String.to_charlist(root)

    {:ok, server} =
      :inets.start(:httpd,
        bind_address: {127, 0, 0, 1},
        port: 0,
        server_name: ~c"localhost",
        server_root: root,
        document_root: root,
        modules: [:mod_alias, :mod_get, :mod_head]
      )

    try do
      port = :httpd.info(server)[:port]
      plan = Nerves.build_plan()

      packages =
        Enum.map(plan.packages, fn package ->
          downloads =
            Enum.map(package.downloads, fn download ->
              # リポジトリ、タグ、ファイル名は Nerves の解決結果を使い、接続先だけを変える。
              [{:github_releases, @repo}] = download.sites
              opts = [github_url: "http://127.0.0.1:#{port}", use_gh_cli?: false]
              %{download | sites: [{:github_releases, @repo, opts}]}
            end)

          %{package | downloads: downloads}
        end)

      Nerves.ArtifactResolver.resolve(%{plan | packages: packages})
    after
      :inets.stop(:httpd, server)
    end
  end
end
