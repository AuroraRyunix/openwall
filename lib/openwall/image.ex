defmodule Openwall.Image do
  @moduledoc "What a file really is, by its first bytes. Its name and the browser's word do not count."

  def type(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: "image/png"
  def type(<<0xFF, 0xD8, 0xFF, _::binary>>), do: "image/jpeg"
  def type(<<"GIF8", v, "a", _::binary>>) when v in ~c"79", do: "image/gif"
  def type(<<"RIFF", _::32, "WEBP", _::binary>>), do: "image/webp"
  def type(_), do: nil
end
