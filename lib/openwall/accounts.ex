defmodule Openwall.Accounts do
  @moduledoc """
  The logins and the API key. Both live in the server's env file as hashes;
  `scripts/make_logins.py` makes them.
  """

  @rounds 210_000

  @doc "The username when the password is right, else nil."
  def check(name, password) when is_binary(name) and is_binary(password) do
    name = name |> String.trim() |> String.downcase()
    stored = users()[name]
    # An unknown name costs the same time as a wrong password.
    [salt, hash] = String.split(stored || "bm9ib2R5.bm9ib2R5", ".")
    right? = Plug.Crypto.secure_compare(hash(password, salt), hash)
    if right? and stored != nil, do: name
  end

  def check(_, _), do: nil

  def hash(password, salt) do
    rounds = Application.get_env(:openwall, :hash_rounds, @rounds)

    :sha512
    |> :crypto.pbkdf2_hmac(password, salt, rounds, 32)
    |> Base.url_encode64(padding: false)
  end

  @doc "Changes with the password, so a new password ends the old sessions."
  def fingerprint(name) do
    if stored = users()[name],
      do: :sha256 |> :crypto.hash(stored) |> Base.encode16() |> binary_part(0, 16)
  end

  def api_key?(key) when is_binary(key) do
    stored = Application.get_env(:openwall, :api_key_sha256, "")

    stored != "" and
      Plug.Crypto.secure_compare(Base.encode16(:crypto.hash(:sha256, key), case: :lower), stored)
  end

  def api_key?(_), do: false

  defp users, do: Application.get_env(:openwall, :users, %{})
end
