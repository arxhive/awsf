# awsf - fuzzy AWS helpers (CloudWatch, SQS, S3)
# https://github.com/arxhive/awsf
#
# Commands:
#   cwlogs [query]   browse CloudWatch log groups -> streams -> events
#   cwsearch [query] pick a log group, filter-pattern search across all streams
#   sqs              browse SQS queues and peek at in-flight messages
#   s3 [uri]         browse S3 buckets/prefixes like a file tree, open files
#
# Deps: awscli v2, fzf, jq, bat
# Uses whatever credentials/region your current AWS profile is set to.

# Portable "open a file with the OS default app" (macOS `open`, Linux `xdg-open`).
_awsf_open() {
  if command -v open >/dev/null 2>&1; then
    open "$@"
  elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$@"
  else
    echo "awsf: no opener found (install xdg-open), file at: $*" >&2
    return 1
  fi
}

# CloudWatch Logs - fuzzy find a log group, then drill into its streams.
cwlogs() {
  local log_group query="${1:-}"

  log_group=$(aws logs describe-log-groups --output json | \
    jq -r '.logGroups[].logGroupName' | \
    fzf --query "$query" --header "CLOUDWATCH LOG GROUPS" \
        --preview 'aws logs describe-log-streams --log-group-name {} --order-by LastEventTime --descending --max-items 5 --output json 2>/dev/null | jq -r ".logStreams[]? | \"[\(.lastEventTimestamp / 1000 | strftime(\"%Y-%m-%d %H:%M:%S\"))] \(.logStreamName)\""' \
        --preview-window=down:5:wrap)

  if [ -n "$log_group" ]; then
    _cwlogs_streams "$log_group"
  fi
}

_cwlogs_streams() {
  local log_group=$1
  local stream

  while true; do
    stream=$(
      (
        echo ".."
        aws logs describe-log-streams \
          --log-group-name "$log_group" \
          --order-by LastEventTime \
          --descending \
          --max-items 50 \
          --output json | \
          jq -r '.logStreams[] | "[\(.lastEventTimestamp / 1000 | strftime("%Y-%m-%d %H:%M:%S"))] \(.logStreamName)"'
      ) | fzf --header "STREAMS: $log_group  |  CTRL-R back to groups, ESC to exit" \
            --bind 'ctrl-r:become(echo ..)' \
            --bind 'ctrl-l:reload(echo ".." && aws logs describe-log-streams --log-group-name '"'$log_group'"' --order-by LastEventTime --descending --max-items 50 --output json | jq -r ".logStreams[] | \"[\(.lastEventTimestamp / 1000 | strftime(\"%Y-%m-%d %H:%M:%S\"))] \(.logStreamName)\"")'
    )

    if [ -n "$stream" ]; then
      if [ "$stream" = ".." ]; then
        cwlogs
        return
      else
        local stream_name=$(echo "$stream" | sed 's/^\[[^]]*\] //')
        _cwlogs_show "$log_group" "$stream_name"
      fi
    else
      break
    fi
  done
}

_cwlogs_show() {
  local log_group=$1
  local stream_name=$2
  local result

  result=$(aws logs get-log-events \
    --log-group-name "$log_group" \
    --log-stream-name "$stream_name" \
    --limit 500 \
    --output json 2>&1)

  if [ $? -ne 0 ]; then
    echo "Error: $result"
    return 1
  fi

  local messages
  messages=$(echo "$result" | jq -r '.events[].message' 2>/dev/null)

  if [ $? -eq 0 ] && [ -n "$messages" ]; then
    echo "$messages" | bat --paging=always --pager="less +G"
  else
    local formatted_messages
    formatted_messages=$(echo "$result" | jq -r '.events[] | "\(.timestamp | tonumber / 1000 | strftime("%Y-%m-%d %H:%M:%S")) \(.message)"' 2>/dev/null)

    if [ -n "$formatted_messages" ]; then
      echo "$formatted_messages" | bat --paging=always --pager="less +G"
    else
      echo "Note: JSON parsing failed, showing raw log events" >&2
      echo "$result" | bat --paging=always --pager="less +G" --language=json
    fi
  fi
}

# CloudWatch Logs - search across all streams of a group with a filter pattern.
cwsearch() {
  local log_group query="${1:-}"

  log_group=$(aws logs describe-log-groups --output json | \
    jq -r '.logGroups[].logGroupName' | \
    fzf --query "$query" --header "SELECT LOG GROUP TO SEARCH")

  if [ -n "$log_group" ]; then
    echo -n "Filter pattern (e.g. ERROR, { \$.level = \"error\" }): "
    read filter_pattern
    if [ -n "$filter_pattern" ]; then
      aws logs filter-log-events \
        --log-group-name "$log_group" \
        --filter-pattern "$filter_pattern" \
        --limit 100 \
        --output json | \
        jq -r '.events[] | "[\(.timestamp / 1000 | strftime("%Y-%m-%d %H:%M:%S"))] [\(.logStreamName | .[0:30])] \(.message)"' | \
        fzf --header "RESULTS: $filter_pattern" \
            --preview 'echo {3..} | jq 2>/dev/null || echo {3..}' \
            --preview-window=down:40%:wrap
    fi
  fi
}

# SQS - fuzzy pick a queue, preview its depth, peek at messages without consuming.
sqs() {
  local queue_url

  queue_url=$(aws sqs list-queues --output json | jq -r '.QueueUrls[]?' | \
    fzf --header "SQS QUEUES" \
        --preview 'aws sqs get-queue-attributes --queue-url {} --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible ApproximateNumberOfMessagesDelayed --output json 2>/dev/null | jq ".Attributes"' \
        --preview-window=right:40%:wrap)

  if [ -n "$queue_url" ]; then
    _sqs_preview "$queue_url"
  fi
}

_sqs_preview() {
  local queue_url=$1
  local message_data message_body
  local wait_time=0
  local max_wait=10

  local tmpfile=$(mktemp)

  wait_time=0
  while [ $wait_time -lt $max_wait ]; do
    aws sqs receive-message \
      --queue-url "$queue_url" \
      --max-number-of-messages 10 \
      --visibility-timeout 30 \
      --wait-time-seconds 2 \
      --output json > "$tmpfile" 2>/dev/null

    if [ -s "$tmpfile" ] && grep -q '"Messages"' "$tmpfile"; then
      break
    fi

    wait_time=$((wait_time + 2))
    if [ $wait_time -lt $max_wait ]; then
      echo "No messages yet, waiting... ($wait_time/${max_wait}s)"
    fi
  done

  if [ ! -s "$tmpfile" ] || ! grep -q '"Messages"' "$tmpfile"; then
    echo "No messages in queue after ${max_wait}s"
    rm -f "$tmpfile"
    return
  fi

  local msg_list
  msg_list=$(jq -r '.Messages[] | .MessageId' "$tmpfile" 2>/dev/null)

  if [ -z "$msg_list" ]; then
    msg_list=$(grep -o '"MessageId"[[:space:]]*:[[:space:]]*"[^"]*"' "$tmpfile" | sed 's/"MessageId"[[:space:]]*:[[:space:]]*"//;s/"$//')
  fi

  while true; do
    local selected_line
    selected_line=$(
      {
        echo ".."
        printf '%s\n' "$msg_list"
      } | fzf --header "MESSAGES: $(basename $queue_url)  |  CTRL-R back to queues, ESC to exit" \
          --bind 'ctrl-r:become(echo ..)' \
          --preview "if [ {n} -eq 0 ]; then echo 'Go back to queue selection'; else msg_idx=\$(( {n} - 1 )); message_body=\$(jq -r \".Messages[\$msg_idx].Body\" $tmpfile 2>/dev/null); if [ -n \"\$message_body\" ] && [ \"\$message_body\" != \"null\" ]; then if echo \"\$message_body\" | jq . >/dev/null 2>&1; then echo \"\$message_body\" | jq .; else echo \"\$message_body\"; fi; else echo \"(Empty or failed to extract body)\"; fi; fi" \
          --preview-window=right:50%:wrap
    )

    if [ -n "$selected_line" ]; then
      if [ "$selected_line" = ".." ]; then
        rm -f "$tmpfile"
        sqs
        return
      else
        local msg_idx=0
        while IFS= read -r line; do
          if [ "$line" = "$selected_line" ]; then
            break
          fi
          msg_idx=$((msg_idx + 1))
        done <<< "$msg_list"

        {
          echo "=== SQS Message ==="
          echo ""
          echo "MessageId: $(jq -r ".Messages[$msg_idx].MessageId" "$tmpfile" 2>/dev/null)"
          echo "MD5: $(jq -r ".Messages[$msg_idx].MD5OfBody" "$tmpfile" 2>/dev/null)"
          echo ""
          echo "=== Body ==="
          echo ""

          message_body=$(jq -r ".Messages[$msg_idx].Body" "$tmpfile" 2>/dev/null)

          if [ -n "$message_body" ] && [ "$message_body" != "null" ]; then
            if echo "$message_body" | jq . >/dev/null 2>&1; then
              echo "$message_body" | jq .
            else
              echo "$message_body"
            fi
          else
            echo "(Empty or failed to extract body)"
          fi
        } | bat --paging=always --plain
      fi
    else
      rm -f "$tmpfile"
      break
    fi
  done
}

# S3 - browse buckets and prefixes like a file tree; open files with the OS default app.
# Usage: s3            (pick a bucket)
#        s3 bucket/path
#        s3 s3://bucket/path
s3() {
  local bucket prefix input

  if [ $# -gt 0 ]; then
    input="${1#s3://}"
    input="${input#/}"
    bucket="${input%%/*}"

    if [ -z "$bucket" ]; then
      echo "Usage: s3 [s3://bucket/path | bucket/path]" >&2
      return 1
    fi

    if [[ "$input" == */* ]]; then
      prefix="${input#*/}"
      if [ -n "$prefix" ] && [[ "$prefix" != */ ]]; then
        prefix="${prefix}/"
      fi
    else
      prefix=""
    fi

    _s3_navigate "$bucket" "$prefix"
  else
    bucket=$(aws s3 ls | tr -s ' ' | cut -d' ' -f 3- | fzf --header "BUCKETS")

    if [ -n "$bucket" ]; then
      _s3_navigate "$bucket" ""
    fi
  fi
}

_s3_navigate() {
  local bucket=$1
  local prefix=$2
  local selected tmpfile

  selected=$(
    (
      echo ".."

      aws s3 ls "s3://$bucket/$prefix" | while IFS= read -r line; do
        if echo "$line" | grep -q "^[[:space:]]*PRE"; then
          echo "$line" | awk '{print $2}'
        elif [ -n "$line" ]; then
          echo "$line" | awk '{print $NF}'
        fi
      done
    ) | fzf --header "s3://$bucket/$prefix" --bind 'ctrl-r:become(echo ..)'
  )

  if [ -n "$selected" ]; then
    if [ "$selected" = ".." ]; then
      if [ -z "$prefix" ]; then
        s3
      else
        local parent_prefix=$(echo "$prefix" | sed 's|[^/]*/$||')
        _s3_navigate "$bucket" "$parent_prefix"
      fi
    elif [[ "$selected" == */ ]]; then
      _s3_navigate "$bucket" "${prefix}${selected}"
    else
      tmpfile="/tmp/$selected"
      aws s3 cp "s3://$bucket/$prefix$selected" "$tmpfile"
      _awsf_open "$tmpfile"
    fi
  fi
}
