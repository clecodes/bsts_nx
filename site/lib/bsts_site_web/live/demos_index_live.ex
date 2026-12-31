defmodule BstsSiteWeb.DemosIndexLive do
  @moduledoc """
  The examples index: seven everyday questions, each answered on data where we
  already know the answer.
  """
  use BstsSiteWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Examples")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <div class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Examples"
          title="Seven questions it can answer"
        >
          In each example something happens in the real world and the numbers move. BstsNx works
          out how much of the movement was unusual. We made up the data, so we know the real
          answer, and you can check BstsNx against it.
        </.section_heading>

        <div class="mt-8 grid gap-4 sm:grid-cols-2">
          <.cross_link
            navigate={~p"/demos/places"}
            eyebrow="A chain of 12 stores"
            title="Did the new store layout sell more?"
          >
            Two stores get a new layout and ten don't. The ten show what a normal month looked
            like, so you can compare.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/marketing"}
            eyebrow="An online shop"
            title="Did the ads bring in more orders?"
          >
            A shop runs ads for 30 days. How many of the orders would have come in without them?
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/tv"}
            eyebrow="Three TV ads"
            title="Which TV ad brought in the most visitors?"
          >
            Three ads air on Thursday and Friday, and visits to the website jump. Move the ads
            around and see how the credit is shared when two of them overlap.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/audience"}
            eyebrow="A small TV station"
            title="How many people will watch the game?"
          >
            The ads are sold ten games ahead. Pick the visiting team and the start time, and see
            how big an audience the station can safely promise.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/demand"}
            eyebrow="A shop's next order"
            title="How much coffee should we order?"
          >
            One order has to last three weeks. Order too little and you run out. Order too much and
            it sits on the shelf.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/anomaly"}
            eyebrow="A website"
            title="Is the website slowing down?"
          >
            Pages always load a little faster or slower. Add a slowdown on Monday at 3 pm and see
            whether BstsNx notices it.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/policy"}
            eyebrow="A town's roads"
            title="Did the lower speed limit prevent crashes?"
          >
            A town lowers its speed limit in January. Were there fewer crashes that year than there
            would have been?
          </.cross_link>
        </div>

        <.cross_link
          navigate={~p"/check"}
          eyebrow="Your own numbers"
          title="Could your data show whether a change worked?"
          class="mt-14"
        >
          Upload daily numbers from several places. See how big an effect would have to be for you
          to notice it, before you spend money on the change.
        </.cross_link>

        <div class="mt-4 grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/engine"}
            eyebrow="How it works"
            title="The method in six steps"
          >
            One idea per page, starting with why it is so easy to be fooled by luck.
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
