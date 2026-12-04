defmodule BacView.Application do
  @moduledoc false

  require Logger

  use Application

  @impl true
  def start(_type, _args) do
    load_all_bacstack_modules()
    configure_bacstack_logging()
    maybe_configure_desktop_locale()

    session_children = [
      {Registry, keys: :unique, name: BacView.BACnet.DeviceRegistry},
      BacView.BACnet.DeviceSessionSupervisor
    ]

    bacnet_children =
      if Application.get_env(:bacview, :start_bacnet, true) do
        [
          BacView.BACnet.Cache,
          BacView.BACnet.Stack,
          BacView.BACnet.ForeignRegistration,
          BacView.BACnet.Discovery,
          BacView.BACnet.SubscriptionManager,
          BacView.BACnet.NotificationClassRecipient,
          BacView.BACnet.AlarmEvent,
          BacView.BACnet.NetworkNumber
        ] ++ session_children
      else
        session_children
      end

    # credo:disable-for-lines:11 Credo.Check.Refactor.AppendSingleItem
    children =
      [
        BacViewWeb.Telemetry,
        {Phoenix.PubSub, name: BacView.PubSub},
        BacView.Settings,
        BacView.LogStore,
        BacViewWeb.LocaleStore
      ] ++
        bacnet_children ++
        [BacViewWeb.Endpoint] ++
        desktop_window_children()

    opts = [strategy: :one_for_one, name: BacView.Supervisor]

    case Supervisor.start_link(children, opts) do
      {:ok, _pid} = ok ->
        _attach_result = BacView.LogStore.attach()
        maybe_start_bacnet_runtime()
        ok

      other ->
        other
    end
  end

  @impl true
  def config_change(changed, _new, removed) do
    BacViewWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  if Application.compile_env(:bacview, :desktop_mode) do
    defp maybe_configure_desktop_locale() do
      detected =
        System.get_env("BACVIEW_DESKTOP_LOCALE") ||
          Application.get_env(:gettext, :default_locale) ||
          Application.get_env(:bacview, BacViewWeb.Gettext)[:default_locale] ||
          "de"

      Application.put_env(:bacview, BacViewWeb.Gettext, default_locale: detected)
      Gettext.put_locale(BacViewWeb.Gettext, detected)
    end

    defp desktop_window_children() do
      pubsub = System.get_env("ELIXIRKIT_PUBSUB")

      [
        {ElixirKit.PubSub, connect: pubsub || :ignore, on_exit: fn -> System.stop() end},
        {Task,
         fn ->
           if pubsub do
             case BacViewWeb.Endpoint.server_info(:http) do
               {:ok, {ip, port}} ->
                 # Prefer loopback in the webview URL so Tauri remote IPC ACL
                 # (http://127.0.0.1:*) matches, even if the server bound to 0.0.0.0.
                 host =
                   case ip do
                     {0, 0, 0, 0} -> "127.0.0.1"
                     {0, 0, 0, 0, 0, 0, 0, 0} -> "127.0.0.1"
                     _ip -> List.to_string(:inet.ntoa(ip))
                   end

                 ElixirKit.PubSub.broadcast(
                   "messages",
                   "ready:http://#{host}:#{port}"
                 )

               {:error, reason} ->
                 Logger.error("Unable to determine server address, reason: " <> inspect(reason))
                 System.stop(1)
             end
           end
         end}
      ]
    end
  else
    defp maybe_configure_desktop_locale(), do: :ok
    defp desktop_window_children(), do: []
  end

  @doc false
  def get_git_suffix() do
    on_tag? =
      try do
        case System.cmd("git", ["describe", "--exact-match", "--tags"], stderr_to_stdout: true) do
          {_out, 0} -> true
          _other -> false
        end
      rescue
        _other -> false
      end

    if on_tag? do
      ""
    else
      try do
        case System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) do
          {out, 0} ->
            case String.trim(out) do
              "" -> ""
              sha -> "+" <> sha
            end

          _other ->
            ""
        end
      rescue
        _other -> ""
      end
    end
  end

  defp maybe_start_bacnet_runtime() do
    if Application.get_env(:bacview, :start_bacnet, true) do
      case BacView.BACnet.Stack.Boot.start_runtime() do
        :ok ->
          BacView.BACnet.StartupScan.maybe_start()
          :ok

        {:error, reason} ->
          require Logger
          Logger.warning("BACnet stack is offline until settings are fixed: #{inspect(reason)}")
      end
    end
  end

  # We need to make sure all bacstack modules are loaded in :prod
  # So we just do it always, it doesn't hurt us
  defp load_all_bacstack_modules() do
    {:ok, modules} = :application.get_key(:bacstack, :modules)

    for module <- modules do
      Code.ensure_loaded(module)
    end
  end

  # By default, suppress verbose debug logs from the bacstack library.
  # Pass --bacstack-debug (or set BACSTACK_DEBUG=1) at startup to enable them.
  defp configure_bacstack_logging() do
    args =
      System.argv() ++
        Enum.map(:init.get_plain_arguments(), &to_string/1)

    enabled? =
      "--bacstack-debug" in args or
        System.get_env("BACSTACK_DEBUG") in ["1", "true", "yes"] or
        System.get_env("BACVIEW_BACSTACK_DEBUG") in ["1", "true", "yes"]

    level = if enabled?, do: :debug, else: :info
    Logger.put_application_level(:bacstack, level)
  end
end
