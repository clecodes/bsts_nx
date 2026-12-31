defmodule BstsSiteWeb.EngineIndexLive do
  @moduledoc """
  The "How it works" index: the method in six steps, one idea per page, each
  with something to play with.
  """
  use BstsSiteWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "How it works")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:engine}>
      <div class="mx-auto max-w-4xl">
        <.section_heading level={1} eyebrow="How it works" title="The method in six steps">
          Everything on this site does the same three things. First, learn what is normal. Then,
          predict what would have happened if nothing had changed. Last, compare the prediction
          with what really happened. These six pages show how, one idea at a time. No math needed.
        </.section_heading>

        <.mantra class="my-8 justify-center" />

        <div class="grid gap-4 sm:grid-cols-2">
          <.cross_link
            navigate={~p"/engine/noise"}
            eyebrow="Step 1"
            title="Can you tell a real change from luck?"
          >
            A quiz. Four lines wander around, and only one of them was really pushed.
            It is harder than it looks.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/kalman"}
            eyebrow="Step 2"
            title="Finding the real value behind shaky measurements"
          >
            A cheap thermometer never gives quite the right reading. How do you work out the real
            temperature?
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/smoother"}
            eyebrow="Step 3"
            title="Looking back makes it more accurate"
          >
            At the end of the day you know more about noon than you did at noon.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="Step 4"
            title="Working out how random the data is"
          >
            Nobody tells you how shaky your measurements are. The computer can work it out by
            guessing, checking and guessing again.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/compose"}
            eyebrow="Step 5"
            title="Building a model from simple parts"
          >
            Slow growth, a weekly rhythm, the effect of the weather. Pick the parts that fit your
            data and add them together.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="Step 6"
            title="Predicting what would have happened"
          >
            Imagine the future without the change, many times over, and see where the real one
            lands.
          </.cross_link>
        </div>

        <div class="mt-14 grid gap-4 md:grid-cols-2">
          <.cross_link navigate={~p"/demos"} eyebrow="Examples" title="Seven questions it can answer">
            Stores, ads, coffee orders, a slow website, a speed limit.
          </.cross_link>
          <.cross_link navigate={~p"/trust"} eyebrow="Can I trust it?" title="We check its answers">
            How often it is right, how to catch a bad result, and what it can't do.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
