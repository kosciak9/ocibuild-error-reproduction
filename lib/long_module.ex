# This module name produces a .beam filename of 101 characters:
# Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
#
# This exceeds the 100-byte POSIX ustar name field limit and triggers the ocibuild_tar bug.

defmodule AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options do
  @moduledoc """
  A module with a name long enough to trigger the ocibuild_tar filename truncation bug.
  This mirrors a real module from ash_authentication 4.13.4.
  """

  def hello do
    "Hello from the long-named module!"
  end
end
