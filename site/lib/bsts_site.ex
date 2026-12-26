defmodule BstsSite do
  @moduledoc """
  BstsSite keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @doc "Version of the BstsNx library this site is built against."
  def library_version, do: to_string(Application.spec(:bsts_nx, :vsn))

  @doc "Hex requirement for the current BstsNx minor release."
  def library_requirement do
    %Version{major: major, minor: minor} = Version.parse!(library_version())
    "~> #{major}.#{minor}"
  end
end
