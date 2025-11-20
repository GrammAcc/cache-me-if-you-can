defmodule CacheMeIfYouCan.ReactiveCache do
  @moduledoc """
  Struct that defines a cached property configuration.
  """

  @enforce_keys [:cb, :key, :deps, :default_value]
  defstruct [:cb, :key, :deps, :default_value]

  @type t :: %__MODULE__{
          cb: (map() -> map()),
          key: atom(),
          deps: list(atom()),
          default_value: term(),
        }
end
