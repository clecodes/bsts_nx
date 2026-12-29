defmodule BstsSiteWeb.MemoryUpload do
  @moduledoc """
  Keeps an uploaded file in memory. LiveView's default writer puts it in a
  temporary file, and `/check` promises visitors that their file is not saved.

  The upload's `:max_file_size` bounds how much is held.
  """
  @behaviour Phoenix.LiveView.UploadWriter

  @impl true
  def init(_opts), do: {:ok, []}

  @impl true
  def meta(chunks), do: %{content: IO.iodata_to_binary(chunks)}

  @impl true
  def write_chunk(data, chunks), do: {:ok, [chunks, data]}

  @impl true
  def close(chunks, :done), do: {:ok, chunks}
  def close(_chunks, _reason), do: {:ok, []}
end
