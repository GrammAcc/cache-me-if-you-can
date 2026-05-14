defmodule CacheMeIfYouCan.LiveViewCache do
  @moduledoc """
  This module provides reactive caching for a LiveView process.

  To enable reactive properties, simply `use CacheMeIfYouCan.LiveViewCache` from
  a LiveView module.

  > #### Important {: .info}
  >
  > The `LiveViewCache` must be `use`d **AFTER** the `LiveView` behavior or the `on_mount/1` hook
  > that sets up the reactive cache will not be registered.
  >
  > Good:
  >
  > ```elixir
  > use Phoenix.LiveView
  > use CacheMeIfYouCan.LiveViewCache
  > ```
  >
  > Bad:
  > ```elixir
  > use CacheMeIfYouCan.LiveViewCache
  > use Phoenix.LiveView
  > ```


  ## Quickstart Example

  ```elixir
    defmodule MyApp.UsersLive do
      @moduledoc \"""
      A live list of users that can be filtered by role and status and sorted on username.
      Pagination, sorting, and filtering are all driven by the query params in the URL.
      The list of users and the total page count will be automatically recomputed when
      any of the constituent data points are updated via the query params.
      \"""

      use Phoenix.LiveView

      # We have to `use` the `LiveViewCache` in order to initialize the `@reactive_cache`s.
      # This must come after the `use Phoenix.LiveView` call or the on_mount hook will not be registered.
      use CacheMeIfYouCan.LiveViewCache

      # Configure the cached/computed properties and their deps at compile-time.
      @reactive_cache [
        key: :user_list,
        default_value: [],
        deps: [:sort_order, :page_no, :page_size, :filters],
        cb: &__MODULE__.refresh_data/2,
      ]
      @reactive_cache [
        key: :page_count,
        default_value: 1,
        deps: [:page_size, :filters],
        cb: &__MODULE__.refresh_data/2,
      ]

      # Callback to compute the :user_list cached assign.
      def refresh_data(socket, :user_list) when is_reactive(socket) do
        %{filters: filters} = socket.assigns
        %{sort_order: sort_order} = socket.assigns
        %{page_no: page_no, page_size: page_size} = socket.assigns

        stream_async(socket, :user_list, fn ->
          res =
            from(User)
            |> filter_user_query(filters)
            |> order_by([user: u], {^sort_order, :username})
            |> limit(^page_size)
            |> offset((^page_no - 1) * ^page_size)
            |> Repo.all()

          {:ok, res, reset: true}
        end)
      end

      # Callback to compute the :page_count cached assign.
      def refresh_data(socket, :page_count) when is_reactive(socket) do
        %{filters: filters, page_size: page_size} = socket.assigns

        start_async(socket, :fetch_page_count, fn ->
          from(User)
          |> filter_user_query(filters)
          |> Repo.aggregate(:count)
          |> (&(&1 / page_size)).()
          |> Float.ceil()
          |> trunc()
        end)
      end

      defp filter_user_query(query, filters) do
        Enum.reduce(filters, query, fn {column, value}, acc ->
          where(acc, [user: u], field(u, ^column == ^value))
        end)
      end

      @impl true
      def handle_async(:fetch_page_count, {:ok, 0 = _total_page_count}, socket) do
        updated_socket =
          socket
          |> assign_cached(:page_no, 1)
          |> assign(:page_count, 1)

        {:noreply, updated_socket}
      end

      @impl true
      def handle_async(:fetch_page_count, {:ok, total_page_count}, socket) do
        updated_socket =
          if socket.assigns.page_no > total_page_count do
            socket
            # We use `assign_cached/3` for the `:page_no` here so that it
            # will keep the `:user_list` up to date as well.
            |> assign_cached(:page_no, total_page_count)
            |> assign(:page_count, total_page_count)
          else
            socket
            |> assign(:page_count, total_page_count)
          end

        {:noreply, updated_socket}
      end

      @impl true
      def mount(_params, _session, socket) do
        mounted_socket =
          socket
          # Helper function to initialize the cached properties after assigning their deps.
          |> assign_new_cached(:filters, fn -> [] end)
          |> assign_new_cached(:sort_order, fn -> :asc end)
          |> assign_new_cached(:page_no, fn -> 1 end)
          |> assign_new_cached(:page_size, fn -> 25 end)

        {:ok, mounted_socket}
      end

      @impl true
      def handle_params(params, _uri, socket) do
        # Computed properties allow us to keep the `:user_list` updated with simple
        # declarative assigns from the GET params.
        updated_socket =
          socket
          |> parse_params(params, "sort", :sort_order)
          |> parse_params(params, "page", :page_no)
          |> parse_params(params, "per-page", :page_size)
          |> parse_filter_params(params)

        {:noreply, updated_socket}
      end

      defp parse_params(socket, params, param_key, assigns_key) when is_atom(assigns_key) do
        case Map.get(params, param_key, nil) do
          nil -> socket
          val -> assign_cached(socket, assigns_key, val)
        end
      end

      defp parse_filter_params(socket, %{"filter-by" => keys, "filter" => values}) do
        valid_columns = %{"userrole" => :role, "userstatus" => :status}

        new_filters =
          Enum.zip(keys, values)
          |> Enum.reduce([], fn {key, val} ->
            case Map.get(valid_columns, key, nil) do
              nil -> acc
              col_name -> [{col_name, val} | acc]
            end
          end)

        assign_cached(socket, :filters, new_filters)
      end

      defp parse_filter_params(socket, %{}), do: socket
    end
  ```
  """

  import Phoenix.LiveView, only: [on_mount: 1, connected?: 1]
  import Phoenix.Component, only: [assign: 3, assign_new: 3]
  alias Phoenix.LiveView.Socket
  require Logger

  @doc """
  Guard to check that the socket has a reactive cache configured.
  """
  @doc group: "Guards"
  defguard is_reactive(term)
           when is_struct(term, Socket) and is_map_key(term.assigns, :__reactive_cache__)

  defmacro __using__(_opts) do
    Module.register_attribute(__CALLER__.module, :reactive_cache, accumulate: true)

    quote do
      import CacheMeIfYouCan.LiveViewCache

      on_mount({__MODULE__, :cache_me_if_you_can})

      @before_compile CacheMeIfYouCan.LiveViewCache
    end
  end

  @doc """
  Wraps `Phoenix.Component.assign/3` to automatically bust the cache for any assigns in the
  `t:CacheMeIfYouCan.ReactiveCache.reactive_socket/0` that depend on the `key` being assigned.

  ## Examples

  ```
    def handle_params(%{"page_no" => page_no}, _uri, socket) do
      assign_cached(socket, :page_no, page_no)
    end
  ```
  """
  @spec assign_cached(
          socket :: CacheMeIfYouCan.ReactiveCache.reactive_socket(),
          key :: atom(),
          value :: term()
        ) ::
          CacheMeIfYouCan.ReactiveCache.reactive_socket()
  def assign_cached(socket, key, value) do
    socket
    |> assign(key, value)
    |> bust_cache(key, true)
  end

  @doc """
  Wraps `Phoenix.Component.assign_new/3` to automatically bust the cache for any assigns in the
  `t:CacheMeIfYouCan.ReactiveCache.reactive_socket/0` that depend on the `key` being assigned.

  This function adds some QoL to Phoenix's assign_new function for use in the
  `c:Phoenix.LiveView.mount/3` callback. It checks the socket is connected
  automatically and only computes the cached assigns on the connected render.

  In other words, the following are roughly equivalent:

  ```
    def mount(_, _, socket) do
      if connected?(socket) do
        socket
        |> assign_new(:page_no, fn -> 1 end)
        |> assign_new(:page_size, fn -> 25 end)
        |> assign_new(:filters, fn -> [] end)
        |> assign_new(:users_list, fn -> [] end)
        |> assign_new(:page_count, fn -> 1 end)
        |> refresh_users_list()
        |> refresh_page_count()
      else
        socket
        |> assign_new(:page_no, fn -> 1 end)
        |> assign_new(:page_size, fn -> 25 end)
        |> assign_new(:filters, fn -> [] end)
        |> assign_new(:users_list, fn -> [] end)
        |> assign_new(:page_count, fn -> 1 end)
      end
    end
  ```

  and

  ```
    def mount(_, _, socket) do
      socket
      |> assign_new_cached(:page_no, fn -> 1 end)
      |> assign_new_cached(:page_size, fn -> 25 end)
      |> assign_new_cached(:filters, fn -> [] end)
    end
  ```

  This works best if the `t:CacheMeIfYouCan.ReactiveCache.reactive_callback/0` functions configured
  in the `t:CacheMeIfYouCan.ReactiveCache.reactive_socket/0` are async, which is generally always
  preferable.

  > #### Note on Streams {: .info}
  >
  > If you need to configure a stream for a computed property via
  > `Phoenix.LiveView.stream_configure/3`, the `stream_configure/3` call must come
  > before any calls to `assign_new_cached/3`. This is because the `assign_new_cached/3`
  > helper will trigger the computation for the stream, which will cause the stream to
  > initialize with the default configuration before the call to `stream_configure/3` has
  > modified the socket. This race condition will usually result in an
  > "(Argument Error) cannot configure stream :assign_key after it has been streamed" error.
  >
  > The solution is to either forego the use of `assign_new_cached/3` and manually initialize defaults
  > for all assigns, or simply call `stream_configure/3` before any calls to `assign_new_cached/3`.
  > As long as the stream is correctly configured before the computation is triggered, the initial
  > computation for the stream assign will still work as expected.

  ## Examples

  ```
    def mount(_params, _session, socket) do
      socket
      |> stream_configure(:user_list, dom_id: &("user-\#{&1.user_id}"))
      |> assign_new_cached(:page_no, fn -> 1 end)
      |> assign_new_cached(:page_size, fn -> 25 end)
      |> assign_new_cached(:filters, fn -> [] end)
    end
  ```
  """
  @spec assign_new_cached(
          socket :: CacheMeIfYouCan.ReactiveCache.reactive_socket(),
          key :: atom(),
          fun :: (-> term())
        ) ::
          CacheMeIfYouCan.ReactiveCache.reactive_socket()
  def assign_new_cached(socket, key, fun) when is_reactive(socket) and is_atom(key) do
    if connected?(socket) do
      socket
      |> assign_new(key, fun)
      |> assign_default_cached_value(key)
      |> bust_cache(key, false)
    else
      socket
      |> assign_new(key, fun)
      |> assign_default_cached_value(key)
    end
  end

  @doc """
  Forces recomputation of the specified reactive assign.

  This can be used to manually trigger a refresh of a particular assign from a module
  that doesn't hold a reference to the `t:CacheMeIfYouCan.ReactiveCache.reactive_callback/0`
  configured to update it.

  ## Examples

    ```
      def handle_info(:user_updated, {:ok, _user_data}, socket) do
        invalidate_cache(socket, :users_list)
      end
    ```
  """
  @spec invalidate_cache(
          socket :: CacheMeIfYouCan.ReactiveCache.reactive_socket(),
          cache_key :: atom()
        ) :: CacheMeIfYouCan.ReactiveCache.reactive_socket()
  def invalidate_cache(socket, cache_key) when is_reactive(socket) and is_atom(cache_key) do
    rc =
      socket
      |> extract_reactive_cache()
      |> Enum.find(fn rc -> rc.key == cache_key end)

    case rc.cb do
      cb when is_function(cb, 1) -> cb.(socket)
      cb when is_function(cb, 2) -> cb.(socket, rc.key)
    end
  end

  defp bust_cache(socket, dep_key, warn_on_incomplete_deps?)
       when is_reactive(socket) and is_atom(dep_key) do
    socket
    |> get_caches_for_dep(dep_key)
    |> Enum.filter(fn rc ->
      # Only attempt to bust caches that have all deps fully populated in the assigns.
      missing_deps = Enum.filter(rc.deps, fn dep -> !Map.has_key?(socket.assigns, dep) end)

      case missing_deps do
        [] ->
          true

        missing ->
          if warn_on_incomplete_deps? do
            Logger.warning(
              "Attempted to run callback for cache key #{inspect(rc.key)} with uninitialized deps #{inspect(missing)}. Skipping..."
            )
          end

          # Filter out the cache key with uninitialized deps.
          false
      end
    end)
    |> Enum.reduce(socket, fn
      rc, acc when is_function(rc.cb, 1) -> rc.cb.(acc)
      rc, acc when is_function(rc.cb, 2) -> rc.cb.(acc, rc.key)
    end)
  end

  defp assign_default_cached_value(socket, dep_key) when is_reactive(socket) and is_atom(dep_key) do
    socket
    |> get_caches_for_dep(dep_key)
    |> Enum.reduce(socket, fn rc, acc -> assign_new(acc, rc.key, fn -> rc.default_value end) end)
  end

  defp get_caches_for_dep(socket, dep_key) when is_reactive(socket) and is_atom(dep_key) do
    socket
    |> extract_reactive_cache()
    |> Enum.filter(fn rc -> dep_key in rc.deps end)
  end

  defp extract_reactive_cache(%Socket{assigns: %{__reactive_cache__: rc}}) when is_list(rc), do: rc

  defmacro __before_compile__(_env) do
    # For some reason, the module attributes of the caller are not accessible from the quoted
    # block, so we have to bind the module attributes to a variable in the macro scope, then
    # unquote in the quote block to access the attributes in the generated functions.

    caller = __CALLER__.module

    cached =
      Module.get_attribute(caller, :reactive_cache)
      |> Enum.map(fn kw ->
        Macro.escape(struct!(CacheMeIfYouCan.ReactiveCache, kw))
      end)

    quote do
      def on_mount(:cache_me_if_you_can, _params, _assigns, socket) do
        updated_socket =
          socket
          |> assign(:__reactive_cache__, unquote(cached))

        {:cont, updated_socket}
      end
    end
  end
end
