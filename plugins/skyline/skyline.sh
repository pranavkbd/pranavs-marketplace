#!/usr/bin/env bash
# Skyline: a cost status line for Claude Code.
# Reads the status line JSON on stdin and prints a stacked bar chart of API cost per call for
# every message in the session.
# Needs: bash, jq, awk (BSD or GNU). See SPEC.md for the full spec.
# Prints no context bar or model/branch line: run another status line above it for those.
export LC_NUMERIC=C
input=$(cat)
j() { printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null; }
tp=$(j '.transcript_path')
R=$'\e[0m'; DIM=$'\e[2m'

# Chart: API cost per call since the document started (resets on /clear or compaction).
# One column per call, so a message is as wide as its calls, with a thin gap at the start of each
# message; the chart grows as you go and, when full, older messages scroll off. Height = average
# API cost per call at each call's model prices, stacked: re-read (teal), new input (amber), output (red).
# Top of chart rescales: the first of 1¢, 2¢, 5¢, 10¢, ... at least as tall as the tallest bar.
# Labels sit to the right of the bars: legend with each layer's share of tokens and its cost, a total,
# and the message/call count on the baseline row. Under the baseline: the running token count.
# Settings: STATUSLINE_CHART_WIDTH (default: terminal width - 80), STATUSLINE_CHART_ROWS (default 6).
chart_lines=""
if [ -n "$tp" ] && [ -f "$tp" ]; then
  # widest the chart may grow: terminal width (Claude Code sets COLUMNS) minus ~80 for the axis and labels
  W=${STATUSLINE_CHART_WIDTH:-$(( ${COLUMNS:-140} - 80 ))}; [ "$W" -lt 20 ] && W=20
  data=$(jq -nr '
    # API price per million tokens for a model: [input, output, cache read]. Cache writes cost
    # 1.25x input (5-minute cache) or 2x input (1-hour cache). Unknown models use Opus 5.5 prices.
    def price: (. // "") as $m
      | if   ($m|test("fable-5-2|mythos-5-2")) then [8, 40, 0.20]
        elif ($m|test("fable-5-1|mythos-5-1")) then [10, 50, 0.25]
        elif ($m|test("fable-5|mythos-5"))     then [10, 50, 1.00]
        elif ($m|test("opus-5-5"))             then [4, 20, 0.20]
        elif ($m|test("opus-5|opus-4-[5-8]"))  then [5, 25, 0.50]
        elif ($m|test("sonnet-5-5"))           then [2, 10, 0.10]
        elif ($m|test("sonnet-5"))             then [2, 10, 0.20]
        elif ($m|test("sonnet-4"))             then [3, 15, 0.30]
        elif ($m|test("haiku-5-5"))            then [0.10, 0.50, 0.01]
        elif ($m|test("haiku-4-5"))            then [1, 5, 0.10]
        else [4, 20, 0.20] end;
    reduce inputs as $e ({t:0, seen:{}, calls:[], tf:0, tn:0, to:0, cf:0, cn:0, co:0, ctok:0};
      if ($e.isCompactSummary==true) then .calls=[] | .t+=1
      elif ($e.type=="user" and $e.isMeta!=true and $e.isSidechain!=true
          and (($e.message.content|type)=="string" or any($e.message.content[]?; .type=="text"))) then .t+=1
      elif ($e.type=="assistant" and $e.isSidechain!=true and $e.message.model!="<synthetic>" and $e.message.usage and (.seen[$e.message.id]|not)) then
        .seen[$e.message.id]=true
        | ($e.message.usage) as $u | ($e.message.model|price) as $p
        | ($u.cache_creation.ephemeral_1h_input_tokens//0) as $w1
        | (if $u.cache_creation then ($u.cache_creation.ephemeral_5m_input_tokens//0)
           else ($u.cache_creation_input_tokens//0) end) as $w5
        | {rf:($u.cache_read_input_tokens//0),
           rn:(($u.input_tokens//0) + ($u.cache_creation_input_tokens//0)),
           ro:($u.output_tokens//0)} as $k
        # f, n, o: what the call cost in dollars for re-read, new input and output
        | {t:.t, rf:$k.rf, b:.ctok, f:($k.rf*$p[2]/1e6),
           n:((($u.input_tokens//0) + 1.25*$w5 + 2*$w1)*$p[0]/1e6), o:($k.ro*$p[1]/1e6)} as $c
        | .calls += [$c] | .tf += $k.rf | .tn += $k.rn | .to += $k.ro | .cf += $c.f | .cn += $c.n | .co += $c.o | .ctok += $k.rf + $k.rn + $k.ro
      else . end)
    | if (.calls|length)==0 then empty else
      (.calls | group_by(.t) | map({key:(.[0].t|tostring), value:{f:(map(.f)|add/length), n:(map(.n)|add/length), o:(map(.o)|add/length)}}) | from_entries) as $avg
      | "\(.tf) \(.tn) \(.to) \(.calls[-1].rf) \(.cf) \(.cn) \(.co) \(.calls[-1].f)", (.calls[] | "\(.t) \($avg[.t|tostring].f) \($avg[.t|tostring].n) \($avg[.t|tostring].o) \(.b)")
      end' "$tp" 2>/dev/null)
  if [ -n "$data" ]; then
    chart_lines=$(printf '%s\n' "$data" | awk -v W="$W" -v ROWS="${STATUSLINE_CHART_ROWS:-6}" -v DIM="$DIM" -v R="$R" '
      # y-axis prefix, padded with the Braille blank so Claude Code does not trim it
      # (padded by hand: BSD awk pads by bytes, and the cent sign is two bytes)
      function yax(txt,mark,  out,w){ w=txt; gsub(/¢/,"c",w); out=txt; while(length(w)<5){ w=" " w; out=B out }
        return DIM out mark R }
      function k(n){ return (n>=1e9)?sprintf("%.1fB",n/1e9):(n>=1e6)?sprintf("%.1fM",n/1e6):(n>=1e3)?sprintf("%.1fk",n/1e3):sprintf("%d",n) }
      NR==1 { tf=$1; tn=$2; to=$3; Sf=int($5*100+0.5)/100; Sn=int($6*100+0.5)/100; So=int($7*100+0.5)/100; Fl=$8; next }
      # (layer costs are rounded to cents first, so the total is their sum and the legend adds up)
      # costs arrive in dollars; work in tenths of a cent so the scale steps stay whole numbers
      { N++; t[N]=$1; F[N]=$2*1000; Nw[N]=$3*1000; O[N]=$4*1000; Tb[N]=$5 }
      # cost of one call, from dollars: 0.4¢, 3.2¢, 12¢, $1.05
      function pc(d){ return (d<0.0995)?sprintf("%.1f¢",d*100):(d<0.995)?sprintf("%.0f¢",d*100):sprintf("$%.2f",d) }
      # y-axis money label from tenths of a cent: 5¢, 2.5¢, 50¢, $1, $2.5
      function mon(u){ return (u>=1000)?sprintf("$%g",u/1000):sprintf("%g¢",u/10) }
      END {
        C["f"]=73; C["n"]=179; C["o"]=167; H=8*ROWS; B="⠀"
        # empty cells use the Braille blank (U+2800): Claude Code trims leading spaces from each
        # status line row, which would shift rows left and break the chart; this blank is not trimmed
        # one column per call (fixed step, never squeezed), so a message is as wide as its calls;
        # once the chart reaches W columns, the oldest whole messages scroll off the left
        m=0; for(i=1;i<=N;i++){ if(i==1 || t[i]!=t[i-1]){ m++; mf[m]=F[i]; mn[m]=Nw[i]; mo[m]=O[i]; mb[m]=Tb[i]; mc[m]=0 } mc[m]++ }
        first=m; used=mc[m]; while(first>1 && used+mc[first-1]<=W){ first--; used+=mc[first] }
        L=0; mx=0
        for(q=first;q<=m;q++) for(c=0;c<mc[q];c++){ cf[L]=mf[q]; cn[L]=mn[q]; co[L]=mo[q]; tick[L]=(c==0)
          if(mf[q]+mn[q]+mo[q]>mx) mx=mf[q]+mn[q]+mo[q]; L++ }
        # top of chart: first of 1¢, 2¢, 5¢, 10¢, 20¢, 50¢, $1, ... at least as tall as the tallest bar
        M=10; while(M<mx){ M*=(substr(M,1,1)=="2")?2.5:2 }
        note=(first>1)?sprintf("last %d of %d messages", m-first+1, m):sprintf("%d message%s", m, (m==1)?"":"s")
        for(r=ROWS-1;r>=0;r--){ line=(r==ROWS-1)?yax(mon(M),B):(ROWS%2==0 && r==ROWS/2-1)?yax(mon(M/2),B):yax("",B)
          for(j=0;j<L;j++){
            b1=cf[j]/M*H; b2=(cf[j]+cn[j])/M*H; b3=(cf[j]+cn[j]+co[j])/M*H
            # whole cells only: round the top of each layer to a row
            c1=int(b1/8+0.5); c2=int(b2/8+0.5); c3=int(b3/8+0.5); if(c3<1 && b3>0) c3=1
            if(c2<c1)c2=c1; if(c3<c2)c3=c2
            A=(r<c1)?"f":(r<c2)?"n":(r<c3)?"o":""
            ch=(r==ROWS-1 && c3>ROWS)?"▲":(tick[j]?"▐":"█")  # first column is a right-half block: a thin gap starts each bar
            line=line (A==""?B:"\033[38;5;" C[A] "m" ch "\033[0m") }
          pad=""  # labels follow the bars, so they move right as the chart grows
          # legend with this session totals per layer (the total on a light grey band, like a table total row): share of tokens and API cost (all calls)
          tt=tf+tn+to; if(tt<1) tt=1
          lab=(r==ROWS-1)?sprintf("\033[38;5;167m■%s output     %6.1f%% · $%.2f",R,100*to/tt,So): \
              (r==ROWS-2)?sprintf("\033[38;5;179m■%s new input  %6.1f%% · $%.2f",R,100*tn/tt,Sn): \
              (r==ROWS-3)?sprintf("\033[38;5;73m■%s re-read    %6.1f%% · $%.2f",R,100*tf/tt,Sf): \
              (r==ROWS-4 && r>0)?sprintf("\033[1;38;5;235;48;5;250m  total      %7s · $%.2f \033[0m",k(tf+tn+to),Sf+Sn+So): \
              (r==0 && ROWS>=5)?sprintf("%sre-read now %s per call%s",DIM,pc(Fl),R): \
              ""
          print line pad B B lab }
        # x-axis: under the first column of a message, how many tokens the session had used before
        # it (all calls), with a notch in the baseline above it. Labels go left to right; one is skipped
        # unless it starts at least GAP columns after the previous one ends, or if it would run past
        # the bars.
        GAP=4; xl=""; xw=0; col=0; delete notch
        for(q=first;q<=m;q++){ s=k(mb[q]); w=s
          if((xw==0 || col>=xw+GAP) && col+length(w)<=L){ while(xw<col){ xl=xl B; xw++ } xl=xl s; xw+=length(w); notch[col]=1 }
          col+=mc[q] }
        base=""; for(j=0;j<L;j++) base=base ((j in notch)?"┬":"─")  # bottom of the chart
        printf "%s%s%s%s%s%s\n", yax("",B), DIM, base, R, B B, sprintf("\033[1;38;5;141m%s%s %s·%s %d call%s",note,R,DIM,R,N,(N==1)?"":"s")
        printf "%s%s%s%s\n", yax("",B), DIM, xl, R
      }')
  fi
fi
printf "%s" "$chart_lines"
