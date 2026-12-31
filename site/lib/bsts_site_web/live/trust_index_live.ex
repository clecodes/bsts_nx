defmodule BstsSiteWeb.TrustIndexLive do
  @moduledoc """
  The "Can I trust it?" index: tests with known answers, ways to catch a bad
  result, and plain talk about what the library can't do.
  """
  use BstsSiteWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Can I trust it?")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:trust}>
      <div class="mx-auto max-w-4xl">
        <.section_heading level={1} eyebrow="Can I trust it?" title="We check its answers">
          Any program can give you a number. The question is whether the number is right. In real
          life you often never find out. So we make up data where we already know the answer, hide
          the answer from BstsNx, and see what it says.
        </.section_heading>

        <div class="mt-8 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="How often is it right?"
            title="Five tests where we know the answer"
          >
            Five made-up cafés with five different answers. In one of them nothing happened at all.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/diagnostics"}
            eyebrow="With your own data"
            title="Five ways to catch a bad result"
          >
            With real data there is no answer to look up. These five checks can still tell you when
            something is wrong.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/honesty"}
            eyebrow="Limits"
            title="What it can't do"
          >
            Where it comes from, what it can't tell you, and what is slow or missing in version {BstsSite.library_version()}.
          </.cross_link>
        </div>

        <div class="mt-14 grid gap-4 md:grid-cols-2">
          <.cross_link navigate={~p"/demos"} eyebrow="Examples" title="Seven questions it can answer">
            Stores, ads, coffee orders, a slow website, a speed limit.
          </.cross_link>
          <.cross_link navigate={~p"/engine"} eyebrow="How it works" title="The method in six steps">
            One idea per page, and you can play with every one.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
