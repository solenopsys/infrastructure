wrk.method = "POST"
wrk.headers["Content-Type"] = "application/octet-stream"
wrk.headers["Connection"] = "close"
wrk.body = "echo-body-check"

request = function()
  return wrk.format(nil, nil, nil, nil)
end
