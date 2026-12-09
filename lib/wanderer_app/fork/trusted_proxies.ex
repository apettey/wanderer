defmodule WandererApp.Fork.TrustedProxies do
  @moduledoc """
  The client's IP address behind reverse proxies (`WANDERER_TRUSTED_PROXIES`).

  `parse/1` reads the setting: comma-separated IP addresses and CIDR ranges,
  IPv4 or IPv6 (e.g. `10.10.0.0/16, 172.16.0.0/12, ::1`).

  `client_ip/3` returns the address of the connection when it does not come from
  a trusted proxy (so a client can't pick its own address). When it does, the
  client is the right-most `X-Forwarded-For` entry that is not a trusted proxy:
  each proxy appends the address it received the request from, and everything
  to the left of the last trusted proxy's entry may have been made up by the
  client. If every entry is trusted, the left-most one is the client; an entry
  that is not an IP address stops the walk at the last address found.

  IPv4-mapped IPv6 addresses (`::ffff:10.0.0.1`), in the setting and in
  requests, count as IPv4.
  """

  import Bitwise

  @type cidr :: {4 | 6, non_neg_integer(), non_neg_integer()}

  @doc "Parses `WANDERER_TRUSTED_PROXIES`. `{:error, entry}` names the first invalid entry."
  @spec parse(String.t() | nil) :: {:ok, [cidr]} | {:error, String.t()}
  def parse(nil), do: {:ok, []}

  def parse(value) when is_binary(value) do
    value
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.reduce_while({:ok, []}, fn entry, {:ok, acc} ->
      case parse_cidr(entry) do
        {:ok, cidr} -> {:cont, {:ok, [cidr | acc]}}
        :error -> {:halt, {:error, entry}}
      end
    end)
    |> case do
      {:ok, cidrs} -> {:ok, Enum.reverse(cidrs)}
      error -> error
    end
  end

  @doc "Whether `ip` (an `:inet` address tuple) is in one of `cidrs`."
  @spec trusted?(:inet.ip_address(), [cidr]) :: boolean()
  def trusted?(ip, cidrs) do
    {family, bits, int} = to_int(normalize(ip))

    Enum.any?(cidrs, fn {cidr_family, network, prefix} ->
      cidr_family == family and int >>> (bits - prefix) == network >>> (bits - prefix)
    end)
  end

  @doc """
  The client's address, given the connection's `remote_ip`, the request's
  `X-Forwarded-For` header values (in order) and the trusted proxies.
  """
  @spec client_ip(:inet.ip_address(), [String.t()], [cidr]) :: :inet.ip_address()
  def client_ip(remote_ip, _forwarded_for, []), do: remote_ip

  def client_ip(remote_ip, forwarded_for, cidrs) do
    if trusted?(remote_ip, cidrs) do
      forwarded_for
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)
      |> Enum.reverse()
      |> walk(remote_ip, cidrs)
    else
      remote_ip
    end
  end

  defp walk([], last, _cidrs), do: last

  defp walk([entry | rest], last, cidrs) do
    case parse_ip(entry) do
      {:ok, ip} ->
        ip = normalize(ip)
        if trusted?(ip, cidrs), do: walk(rest, ip, cidrs), else: ip

      :error ->
        last
    end
  end

  defp parse_cidr(entry) do
    {address, prefix} =
      case String.split(entry, "/", parts: 2) do
        [address] -> {address, nil}
        [address, prefix] -> {address, prefix}
      end

    with {:ok, ip} <- parse_ip(address),
         {_family, bits, _int} = to_int(ip),
         {:ok, prefix} <- parse_prefix(prefix, bits) do
      {family, bits, int, prefix} = mapped_to_ipv4(ip, prefix)
      {:ok, {family, int >>> (bits - prefix) <<< (bits - prefix), prefix}}
    end
  end

  # An IPv4-mapped entry (::ffff:a.b.c.d, /96 or longer) is the IPv4 range, since
  # addresses are checked as IPv4 too
  defp mapped_to_ipv4({0, 0, 0, 0, 0, 0xFFFF, _, _} = ip, prefix) when prefix >= 96 do
    {family, bits, int} = to_int(normalize(ip))
    {family, bits, int, prefix - 96}
  end

  defp mapped_to_ipv4(ip, prefix) do
    {family, bits, int} = to_int(ip)
    {family, bits, int, prefix}
  end

  defp parse_prefix(nil, bits), do: {:ok, bits}

  defp parse_prefix(prefix, bits) do
    if String.match?(prefix, ~r/^\d{1,3}$/) and String.to_integer(prefix) <= bits,
      do: {:ok, String.to_integer(prefix)},
      else: :error
  end

  defp parse_ip(string) do
    case :inet.parse_strict_address(String.to_charlist(string)) do
      {:ok, ip} -> {:ok, ip}
      {:error, _} -> :error
    end
  end

  defp normalize({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}

  defp normalize(ip), do: ip

  defp to_int({a, b, c, d}), do: {4, 32, a <<< 24 ||| b <<< 16 ||| c <<< 8 ||| d}

  defp to_int({_, _, _, _, _, _, _, _} = ip),
    do: {6, 128, ip |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< 16 ||| &1))}
end
