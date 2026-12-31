hash = fn password -> "salt." <> Openwall.Accounts.hash(password, "salt") end

Application.put_env(:openwall, :users, %{
  "alice" => hash.("right one"),
  "bob" => hash.("other one")
})

Application.put_env(
  :openwall,
  :api_key_sha256,
  Base.encode16(:crypto.hash(:sha256, "the key"), case: :lower)
)

ExUnit.start()
