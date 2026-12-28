# encoding: UTF-8
#
# gebint.rb - send one bent ("gebint") to a LayOut page, with dimensions
#
# Custom addition, not part of Clark Bremer's TF Extensions (own file, so that
# upstream updates merge without conflicts).
#
# Works on the scene you are in: the front bent of what is visible. Selecting
# two or more timbers (or one group of timbers) first overrules that.
#
# The timbers are saved to a separate .skp in the folder "gebinten" and
# placed to scale on an A3 page in "<model> - gebinten.layout". The user's model
# itself is not changed. Dimensions (cm):
#   every beam   - one tape from the start of that beam: posts, braces, length
#                  (sills below the drawing, other beams above it)
#   no sill      - posts from the outside of the left post, below the drawing
#   short beams  - between two posts: their length, next to the beam
#   seen on end  - only marks on the beam or post they join
#   heights      - from the top of the sill, or of the next main beam up: beams and
#                  braces next to their post, floors and post lengths on the left
require 'sketchup.rb'

module CB_TF
  module Gebint
    MM    = 1 / 25.4 unless defined?(MM) # one mm in inches (SketchUp's internal unit)
    TOL   = 1.0 * MM unless defined?(TOL)
    TOUCH = 5.0 * MM unless defined?(TOUCH)

    PAPER_W = 420.0 unless defined?(PAPER_W) # A3 landscape, mm
    PAPER_H = 297.0 unless defined?(PAPER_H)
    MARGIN  = 10.0 unless defined?(MARGIN)
    TITLE_H = 15.0 unless defined?(TITLE_H)
    ROW     = 6.0 unless defined?(ROW)       # distance between dimension lines
    STEPS   = [ROW, 5.0, 4.0].freeze unless defined?(STEPS)
    GAP     = 8.0 unless defined?(GAP)       # drawing to first dimension line
    SCALES  = [10, 15, 20, 25, 30, 40, 50, 75, 100].freeze unless defined?(SCALES)

    STRINGS = {
      'en' => {
        menu: 'Send Scene to LayOut...', title: 'Scene to LayOut', name: 'Name', scale: 'Scale 1:', auto: 'Auto',
        save_first: 'Save the model first.',
        select: 'No timbers found. Go to the scene of a bent (nothing selected), or select its timbers first.',
        inside: 'Close the open group or component first.',
        look: 'This view is not straight from the front. Go to the scene of the bent and try again.',
        no_posts: 'No posts or beams found. Look at the timbers straight from the front and try again.',
        bad_scale: 'The scale must be a number, for example 20.',
        too_big: "The drawing does not fit on A3 at 1:%s. Use Auto or a larger number.",
        overwrite: "Page '%s' already exists. Replace it?\nChanges made by hand on that page are lost.",
        locked: "Could not write the LayOut file. Is it open in LayOut?\nClose it and try again.",
        copy_failed: 'Could not save the drawing of the bent.',
        done: "Page '%s' (1:%s) is ready in:\n%s", error: 'Error sending the scene to LayOut:',
        open: 'Open it in LayOut now?',
        check: "The measurements may not be correct:\n\n%s\n\nMake the drawing anyway?",
        leaning: "'%s' is not straight: %s mm off over its length.", more: '... and %s more.',
        unknown: "'%s' is not recognised as a post, beam or brace: no measurements of its own.",
        no_beam: 'No beam found to find the front with: the current view is used instead.',
        view: 'You are not looking straight at the front of these timbers.',
        bad_page: "WARNING: do not use the measurements on this page yet.\n%s",
        bad_dims: '%s dimension(s) do not match the model.',
        bad_units: '%s dimension(s) are not in centimeters.', bad_style: 'Colors or arrows could not be set: %s',
        bad_drawing: 'The drawing and the dimension lines are not aligned (%s mm on paper).',
        not_checked: 'The finished page could not be checked.'
      },
      'nl' => {
        menu: 'Scène naar LayOut...', title: 'Scène naar LayOut', name: 'Naam', scale: 'Schaal 1:', auto: 'Auto',
        save_first: 'Sla het model eerst op.',
        select: 'Geen balken gevonden. Ga naar de scène van een gebint (niets geselecteerd), of selecteer eerst de balken.',
        inside: 'Sluit eerst de geopende groep of component.',
        look: 'Dit aanzicht is niet recht van voren. Ga naar de scène van het gebint en probeer opnieuw.',
        no_posts: 'Geen staanders of liggers gevonden. Bekijk de balken recht van voren en probeer opnieuw.',
        bad_scale: 'De schaal moet een getal zijn, bijvoorbeeld 20.',
        too_big: "De tekening past niet op A3 op schaal 1:%s. Kies Auto of een groter getal.",
        overwrite: "Pagina '%s' bestaat al. Vervangen?\nWat je met de hand op die pagina hebt aangepast, gaat verloren.",
        locked: "Kan het LayOut-bestand niet schrijven. Is het open in LayOut?\nSluit het en probeer opnieuw.",
        copy_failed: 'Kan de tekening van het gebint niet opslaan.',
        done: "Pagina '%s' (1:%s) staat klaar in:\n%s", error: 'Fout bij het versturen van de scène naar LayOut:',
        open: 'Nu openen in LayOut?',
        check: "De maten kloppen misschien niet:\n\n%s\n\nToch de tekening maken?",
        leaning: "'%s' is niet recht: %s mm scheef over de lengte.", more: '... en nog %s.',
        unknown: "'%s' is niet herkend als staander, ligger of schoor: krijgt geen eigen maten.",
        no_beam: 'Geen ligger gevonden om de voorkant mee te bepalen: het huidige aanzicht wordt gebruikt.',
        view: 'Je kijkt niet recht op de voorkant van deze balken.',
        bad_page: "LET OP: gebruik de maten op deze pagina nog niet.\n%s",
        bad_dims: '%s maat/maten komen niet overeen met het model.',
        bad_units: '%s maat/maten staan niet in centimeter.', bad_style: 'Kleuren of pijlen konden niet worden ingesteld: %s',
        bad_drawing: 'De tekening en de maatlijnen liggen niet gelijk (%s mm op papier).',
        not_checked: 'De pagina kon niet worden nagekeken.'
      }
    }.freeze unless defined?(STRINGS)

    MAX_DRIFT = 2.0 * MM unless defined?(MAX_DRIFT) # out of true over a timber's length: warn above this
    MAX_SHIFT = 0.3 unless defined?(MAX_SHIFT)      # drawing against dimension lines, mm on paper

    # A timber in the model: tr = its full transformation, root = the top level
    # group/component it is in (or is).
    Timber = Struct.new(:inst, :tr, :root) unless defined?(Timber)
    MAX_SIZE = 450 * MM unless defined?(MAX_SIZE) # thicker is no timber (masonry): drawn, not dimensioned

    # One timber seen from the front: u = to the right, z = up (inches).
    # kind :end = seen on its end (runs away from the viewer); deep = [front, back].
    Bar = Struct.new(:kind, :pts, :u1, :u2, :z1, :z2, :deep) unless defined?(Bar)
    # dir :h/:v, a..b = measured from/to, ta/tb = the point on the timber that the
    # extension lines run to (z for :h, u for :v), side :below/:above/:left
    # (row = nth line), :local (line = row mm below height "from") or :post (line =
    # row mm to the right of "from").
    Span = Struct.new(:dir, :a, :b, :ta, :tb, :side, :row, :from) unless defined?(Span)

    module_function

    def t(key)
      lang = Sketchup.get_locale.to_s[0, 2].downcase
      (STRINGS[lang] || STRINGS['en'])[key]
    end

    # ---- geometry (no SketchUp or LayOut calls) ---------------------------

    def hull(points)
      # rounded: in a rotated model equal corners differ by a hair, and then a
      # real corner could get lost
      pts = points.map { |p| [p[0].to_f.round(4), p[1].to_f.round(4)] }.uniq.sort
      return pts if pts.size < 3
      half = lambda do |list|
        list.each_with_object([]) do |p, h|
          while h.size > 1 && ((h[-1][0] - h[-2][0]) * (p[1] - h[-2][1]) - (h[-1][1] - h[-2][1]) * (p[0] - h[-2][0])) <= 1e-9
            h.pop
          end
          h << p
        end
      end
      half.call(pts)[0..-2] + half.call(pts.reverse)[0..-2]
    end

    # Direction by the smallest rectangle around the outline, so notches and
    # curved braces do not matter. Returns [length, width, dx, dy] or nil.
    def long_axis(points)
      h = hull(points)
      best = nil
      h.each_with_index do |p, i|
        q = h[(i + 1) % h.size]
        len = Math.hypot(q[0] - p[0], q[1] - p[1])
        next if len < 1e-6
        dx = (q[0] - p[0]) / len
        dy = (q[1] - p[1]) / len
        along  = h.map { |r| r[0] * dx + r[1] * dy }.minmax
        across = h.map { |r| r[1] * dx - r[0] * dy }.minmax
        l = along[1] - along[0]
        w = across[1] - across[0]
        best = [l * w, l, w, dx, dy] if best.nil? || l * w < best[0]
      end
      return nil unless best
      _, l, w, dx, dy = best
      w > l ? [w, l, -dy, dx] : [l, w, dx, dy]
    end

    def make_bar(points)
      us = points.map { |p| p[0].to_f }
      zs = points.map { |p| p[1].to_f }
      kind = :other
      if (axis = long_axis(points))
        l, w, dx, dy = axis
        if l > 1.5 * w && w < MAX_SIZE
          kind = if dy.abs < 0.09 then :beam
                 elsif dx.abs < 0.09 then :post
                 else :brace
                 end
        end
      end
      Bar.new(kind, points, us.min, us.max, zs.min, zs.max)
    end

    # The same timber seen from the side (posts) or from above (beams).
    # front = points as [u, z], deep = the same points as depth from the viewer.
    def side_view(kind, front, deep)
      case kind
      when :post then front.each_with_index.map { |p, i| [deep[i], p[1]] }
      when :beam then front.each_with_index.map { |p, i| [p[0], deep[i]] }
      end
    end

    # How far a post is out of plumb, or a beam out of level, in this view:
    # [part of its length, inches].
    def slant(kind, points)
      l, w, dx, dy = long_axis(points)
      return [0.0, 0.0] unless l && l > 1.5 * w
      part = (kind == :post ? dx : dy).abs
      [part, part * l]
    end

    # A brace that runs away from the viewer (side wall, or lying in a corner)
    # looks like a post or a beam from the front, but is not one.
    def runs_away?(kind, front, deep)
      side = side_view(kind, front, deep)
      side ? slant(kind, side)[0] >= 0.09 : false
    end

    # The dimensions are taken straight across and straight up, so they are only
    # right when this is (almost) zero.
    def drift(kind, front, deep)
      side = side_view(kind, front, deep)
      side ? [front, side].map { |pts| slant(kind, pts)[1] }.max : 0.0
    end

    # marks = [value, touch point]; of equal values the first one is kept.
    def uniq_marks(marks)
      marks.sort_by.with_index { |m, i| [m[0], i] }.each_with_object([]) { |m, r| r << m if r.empty? || m[0] - r[-1][0] > TOL }
    end

    # The main beams, grouped by height, from low to high: together at least 45%
    # of the width, in one or more pieces. They divide the drawing in floors.
    def main_levels(beams, width)
      same = beams.sort_by(&:z1).chunk_while { |a, b| b.z1 - a.z1 < TOUCH && (b.z2 - a.z2).abs < 2 * TOUCH }
      same.select { |l| l.sum { |b| b.u2 - b.u1 } >= 0.45 * width }
    end

    # Which contact faces a brace has: { bottom:/top: => u of the far tip,
    # left:/right: => z of the far tip }
    def brace_ends(b)
      e = {}
      spread = 20 * MM
      low   = b.pts.select { |p| p[1] < b.z1 + TOL }.map { |p| p[0].to_f }
      high  = b.pts.select { |p| p[1] > b.z2 - TOL }.map { |p| p[0].to_f }
      left  = b.pts.select { |p| p[0] < b.u1 + TOL }.map { |p| p[1].to_f }
      right = b.pts.select { |p| p[0] > b.u2 - TOL }.map { |p| p[1].to_f }
      mid_u = (b.u1 + b.u2) / 2
      mid_z = (b.z1 + b.z2) / 2
      e[:bottom] = low.sum / low.size > mid_u ? b.u2 : b.u1 if low.max - low.min > spread
      e[:top]    = high.sum / high.size > mid_u ? b.u2 : b.u1 if high.max - high.min > spread
      e[:left]   = left.sum / left.size > mid_z ? b.z2 : b.z1 if left.max - left.min > spread
      e[:right]  = right.sum / right.size > mid_z ? b.z2 : b.z1 if right.max - right.min > spread
      e
    end

    # The part of a convex outline where axis (0 = u, 1 = z) is at most / at
    # least limit.
    def cut(points, axis, limit, keep_below)
      inside = ->(p) { keep_below ? p[axis] <= limit : p[axis] >= limit }
      points.each_with_index.flat_map do |p, i|
        q = points[(i + 1) % points.size]
        out = inside.call(p) ? [p] : []
        if inside.call(p) != inside.call(q)
          f = (limit - p[axis]) / (q[axis] - p[axis])
          c = [p[0] + (q[0] - p[0]) * f, p[1] + (q[1] - p[1]) * f]
          c[axis] = limit
          out << c
        end
        out
      end
    end

    # Tenons can be drawn in the brace itself. They are inside the post or beam,
    # so the brace is measured up to the face of that timber.
    def without_tenons(brace, posts, beams)
      pts = whole = hull(brace.pts)
      mid = [(brace.u1 + brace.u2) / 2, (brace.z1 + brace.z2) / 2]
      (posts.map { |b| [0, b] } + beams.map { |b| [1, b] }).each do |axis, b|
        near, far, from, to = axis.zero? ? [b.u1, b.u2, b.z1, b.z2] : [b.z1, b.z2, b.u1, b.u2]
        [[near, far, true], [far, near, false]].each do |face, back, below|
          next unless below ? mid[axis] < face : mid[axis] > face
          tips = pts.select { |p| below ? p[axis] > face + TOL : p[axis] < face - TOL }
          next if tips.empty?
          # really in this timber, not passing it or ending somewhere else
          next unless tips.all? { |p| p[1 - axis].between?(from - TOUCH, to + TOUCH) && (below ? p[axis] < back + 10 * TOUCH : p[axis] > back - 10 * TOUCH) }
          rest = cut(pts, axis, face, below)
          pts = rest if rest.size > 2
        end
      end
      return brace if pts.equal?(whole)
      us = pts.map(&:first)
      zs = pts.map(&:last)
      Bar.new(brace.kind, pts, us.min, us.max, zs.min, zs.max, brace.deep)
    end

    def touches?(post, beam)
      post.z2 >= beam.z1 - TOUCH && post.z1 <= beam.z2 + TOUCH && post.u2 > beam.u1 - TOUCH && post.u1 < beam.u2 + TOUCH
    end

    def stands_on?(brace, foot, beam)
      (brace.z1 - beam.z2).abs < TOUCH && foot.between?(beam.u1 - TOL, beam.u2 + TOL)
    end

    # Where the tape starts and stops: the ends of the beam itself, or the face
    # of the post when the beam runs into the side of it (tenon). A beam that is
    # joined to the next one at that post keeps its own end.
    def beam_ends(beam, posts, beams)
      from, to = beam.u1, beam.u2
      same = beams.select { |o| !o.equal?(beam) && (o.z1 - beam.z1).abs < TOUCH && (o.z2 - beam.z2).abs < TOUCH }
      beside = posts.select { |p| p.z1 < beam.z1 + TOL && p.z2 > beam.z2 - TOL }
      unless same.any? { |o| o.u1 < beam.u1 && o.u2 > beam.u1 - TOL }
        post = beside.find { |p| beam.u1 > p.u1 + TOL && beam.u1 < p.u2 }
        from = post.u2 if post
      end
      unless same.any? { |o| o.u2 > beam.u2 && o.u1 < beam.u2 + TOL }
        post = beside.find { |p| beam.u2 < p.u2 - TOL && beam.u2 > p.u1 }
        to = post.u1 if post
      end
      to - from > TOL ? [from, to] : [beam.u1, beam.u2]
    end

    # Does a timber seen on its end really meet this beam or post?
    def meets?(tip, bar)
      tip.u1 < bar.u2 + TOUCH && tip.u2 > bar.u1 - TOUCH && tip.z1 < bar.z2 + TOUCH && tip.z2 > bar.z1 - TOUCH &&
        tip.deep[0] < bar.deep[1] + TOUCH && tip.deep[1] > bar.deep[0] - TOUCH
    end

    # Everything to tick off on a beam: both sides of the posts and of the timbers
    # seen on their end, and the far tip of the braces that stand on it or hang
    # from it.
    def beam_marks(beam, posts, braces, ends)
      marks = ends.select { |t| meets?(t, beam) }.flat_map { |t| [t.u1, t.u2] }
      marks += posts.select { |p| touches?(p, beam) }.flat_map { |p| [p.u1, p.u2] }
      braces.each do |b|
        e = brace_ends(b)
        marks << e[:bottom] if e[:bottom] && stands_on?(b, e[:bottom], beam)
        marks << e[:top] if e[:top] && (b.z2 - beam.z1).abs < TOUCH && e[:top].between?(beam.u1 - TOL, beam.u2 + TOL)
      end
      marks
    end

    # A short beam between two posts: only its length, on the side with most room.
    def rail_length(beam, from, to, beams)
      near = beams.select { |o| !o.equal?(beam) && o.u1 < to && o.u2 > from }
      up   = near.map { |o| o.z1 - beam.z2 }.select { |d| d > 0 }.min || 1e6
      down = near.map { |o| beam.z1 - o.z2 }.select { |d| d > 0 }.min || 1e6
      z, row = up >= down ? [beam.z2, -3.0] : [beam.z1, 6.0]
      Span.new(:h, from, to, z, z, :local, row, z)
    end

    # Gives every beam its lines, from short to long. Beams at the same height
    # share lines where there is room; every height gets its own set of lines.
    # blocks = [[height, lines], ...] in drawing order. Returns the next free line.
    def stack(blocks, side, dims)
      start = 0
      blocks.chunk_while { |a, b| (a[0] - b[0]).abs < TOUCH }.each do |level|
        used = []
        level.each do |_, lines|
          row = -1
          lines.each do |l|
            row += 1
            row += 1 while (used[row] || []).any? { |a, b| l[1] > a + TOL && l[0] < b - TOL }
            (used[row] ||= []) << [l[0], l[1]]
            dims << Span.new(:h, l[0], l[1], l[2], l[3], side, start + row)
          end
        end
        start += used.size + 0.5 unless used.empty?
      end
      [start - 0.5, 0].max
    end

    # Heights start at the top of the main beam below: the sill, or the next beam
    # up ("per floor"). What joins a post is shown next to that post, every beam
    # and brace once. Left of the drawing: the floors, the beams, the posts.
    def heights(bars, posts, braces, beams, levels, ends)
      main = levels.flatten
      low  = bars.min_by(&:z1)
      high = bars.max_by(&:z2)
      dims = []
      columns = Hash.new(0)
      done = []
      at_post = lambda do |post, right, from, z|
        key = [post, (from / TOL).round, (z / TOL).round]
        next if z - from < TOL || done.include?(key)
        done << key
        wall = right ? post.u2 : post.u1
        mm = 6.0 + 5.0 * columns[[post, right]]
        columns[[post, right]] += 1
        dims << Span.new(:v, from, z, wall, wall, :post, right ? mm : -mm, wall)
      end
      floor_at = lambda do |post, z|
        under = main.select { |b| b.z2 < z + TOL && b.u1 < post.u2 + TOUCH && b.u2 > post.u1 - TOUCH }
        under.empty? ? post.z1 : under.map(&:z2).max
      end

      loose = []
      (beams - main).sort_by(&:z1).each do |b|
        from, to = beam_ends(b, posts, beams)
        beside = posts.select { |p| p.z1 < b.z1 + TOL && p.z2 > b.z2 - TOL }
        if (post = beside.find { |p| (p.u2 - from).abs < TOUCH })
          right = true
        elsif (post = beside.find { |p| (p.u1 - to).abs < TOUCH })
          right = false
        else
          loose << b
          next
        end
        base = floor_at.call(post, b.z1)
        [b.z1, b.z2].each { |z| at_post.call(post, right, base, z) }
      end
      braces.sort_by(&:u1).each do |b|
        e = brace_ends(b)
        next unless (z = e[:left] || e[:right])
        wall = e[:left] ? b.u1 : b.u2
        post = posts.find { |p| ((e[:left] ? p.u2 : p.u1) - wall).abs < TOUCH && z.between?(p.z1 - TOUCH, p.z2 + TOUCH) }
        at_post.call(post, !e[:left].nil?, floor_at.call(post, b.z1), z) if post
        # no beam to tick off the other end on: from the post
        far = e[:bottom] || e[:top]
        z = e[:bottom] ? b.z1 : b.z2
        next if far.nil? || beams.any? { |m| (stands_on?(b, far, m) && e[:bottom]) || ((b.z2 - m.z1).abs < TOUCH && far.between?(m.u1 - TOL, m.u2 + TOL)) }
        dims << Span.new(:h, *[wall, far].sort, z, z, :local, 6.0, b.z1) if b.z1 > low.z1 + MAX_SIZE
      end

      # Seen on their end and joined to a post only: how high on that post.
      ends.reject { |t| beams.any? { |b| meets?(t, b) } }.sort_by(&:z1).each do |t|
        post = posts.find { |p| meets?(t, p) }
        next unless post
        base = floor_at.call(post, t.z1)
        [t.z1, t.z2].each { |z| at_post.call(post, t.u1 + t.u2 >= post.u1 + post.u2, base, z) }
      end

      left = []
      base = [low.z1, low.u1]
      floors = []
      levels.each do |l|
        b = l.min_by(&:u1)
        floors << [base[0], b.z1, base[1], b.u1] if b.z1 - base[0] > TOL
        base = [b.z2, b.u1]
      end
      left << floors << levels.map { |l| l.min_by(&:u1) }.map { |b| [b.z1, b.z2, b.u1, b.u1] }
      loose.each do |b|
        under = main.select { |m| m.z2 < b.z1 + TOL }.max_by(&:z2)
        from = under ? [under.z2, under.u1] : [low.z1, low.u1]
        left << [[from[0], b.z1, from[1], b.u1]] << [[from[0], b.z2, from[1], b.u1]]
      end
      posts.sort_by(&:u1).each do |p|
        on = beams.select { |b| (p.u1 + p.u2) / 2 > b.u1 && (p.u1 + p.u2) / 2 < b.u2 }
        foot = on.select { |b| p.z1.between?(b.z1 - TOUCH, b.z2 + TOUCH) }.map(&:z2).max || p.z1
        top  = on.select { |b| p.z2.between?(b.z1 - TOUCH, b.z2 + TOUCH) }.map(&:z1).min || p.z2
        left << [[foot, top, p.u1, p.u1]]
      end
      left << [[low.z1, high.z2, low.u1, high.u1]]
      shown = []
      column = 0
      left.each do |lines|
        lines = lines.reject { |a, b, *| b - a < TOL || shown.any? { |c, d| (a - c).abs < TOL && (b - d).abs < TOL } }
        next if lines.empty?
        lines.each do |a, b, ua, ub|
          shown << [a, b]
          dims << Span.new(:v, a, b, ua, ub, :left, column)
        end
        column += 1
      end
      dims
    end

    def dimensions(bars)
      ends   = bars.select { |b| b.kind == :end }
      bars  -= ends
      posts  = bars.select { |b| b.kind == :post }
      beams  = bars.select { |b| b.kind == :beam }
      return nil if posts.empty? && beams.empty? # a scene can hold beams only
      braces = bars.select { |b| b.kind == :brace }.map { |b| without_tenons(b, posts, beams) }
      levels = main_levels(beams, bars.map(&:u2).max - bars.map(&:u1).min)
      main   = levels.flatten
      dims = []
      rails = []

      # Along every beam: one tape, laid from the start of that beam.
      blocks = { below: [], above: [] }
      beams.each do |b|
        from, to = beam_ends(b, posts, beams)
        marks = beam_marks(b, posts, braces, ends).select { |u| u - from > TOL && to - u > TOL }
        carried = posts.any? { |p| touches?(p, b) && p.z1 < b.z1 - TOUCH }
        if marks.empty? && !main.include?(b)
          rails << rail_length(b, from, to, beams)
        else
          side = carried || (marks.empty? && posts.any?) ? :above : :below
          z = side == :below ? b.z1 : b.z2
          blocks[side] << [z, uniq_marks((marks + [to]).map { |u| [u, z] }).map { |u, _| [from, u, z, z] }]
        end
      end

      # Posts that stand on the ground: from the outside of the left one.
      feet = posts.select { |p| beams.none? { |b| touches?(p, b) && p.z1 > b.z1 - TOUCH } }
      if feet.any?
        ground = feet.map(&:z1).min
        feet = feet.select { |p| p.z1 < ground + MAX_SIZE }
        first = feet.min_by(&:u1)
        marks = feet.flat_map { |p| [[p.u1, p.z1], [p.u2, p.z1]] }
        braces.each do |b|
          foot = brace_ends(b)[:bottom]
          next if foot.nil? || b.z1 > ground + MAX_SIZE || beams.any? { |m| stands_on?(b, foot, m) }
          marks << [foot, b.z1]
        end
        lines = uniq_marks(marks).select { |m| m[0] - first.u1 > TOL }.map { |u, z| [first.u1, u, first.z1, z] }
        blocks[:below] << [first.z1, lines]
      end

      # The same start and the same end are shown once, below the drawing first.
      seen = []
      once = lambda do |a, b|
        old = seen.any? { |c, d| (a - c).abs < TOL && (b - d).abs < TOL }
        seen << [a, b] unless old
        !old
      end
      only_new = ->(list) { list.map { |z, lines| [z, lines.select { |l| once.call(l[0], l[1]) }] } }

      by_height = ->(list) { list.sort_by { |z, l| [-(z / TOUCH).round, l[0] ? l[0][0] : 0] } }
      rows = stack(only_new.call(by_height.call(blocks[:below])), :below, dims)
      bottom = blocks[:below].map { |_, l| l }.reject(&:empty?).map { |l| [l[0][0], l[-1][1], l[0][2]] }.sort
      if bottom.size > 1
        # what the tapes do not show: the openings between the beams, and the total
        bottom.each_cons(2) do |a, b|
          dims << Span.new(:h, a[1], b[0], a[2], b[2], :below, 0) if b[0] - a[1] > TOL && once.call(a[1], b[0])
        end
        last = bottom.max_by { |x| x[1] }
        dims << Span.new(:h, bottom[0][0], last[1], bottom[0][2], last[2], :below, rows) if once.call(bottom[0][0], last[1])
      end
      stack(only_new.call(by_height.call(blocks[:above])), :above, dims)
      dims.concat(rails.sort_by { |d| -d.ta }.select { |d| once.call(d.a, d.b) })

      dims.concat(heights(bars, posts, braces, beams, levels, ends))
      dims.reject { |d| (d.b - d.a).abs < TOL }.uniq { |d| [d.dir, d.side, d.row, d.from, (d.a / TOL).round, (d.b / TOL).round] }
    end

    # box = [u1, u2, z1, z2] of everything drawn. Returns the scale, the viewport
    # and all dimension lines in paper mm, or nil if it does not fit.
    # With many lines they are drawn closer together rather than on a tiny drawing.
    def place(box, dims, scale = nil, step = nil)
      if step.nil?
        tries = (scale ? [scale] : SCALES).product(STEPS).sort_by { |s, st| s * ROW / st }
        return tries.lazy.map { |s, st| place(box, dims, s, st) }.find { |r| r }
      end
      rows = ->(side) { (dims.select { |d| d.side == side }.map(&:row).max || -1) + 1 }
      strip = ->(n) { n.zero? ? 4.0 : GAP + (n - 1) * step + 5.0 }
      w = (box[1] - box[0]) / MM / scale
      h = (box[3] - box[2]) / MM / scale
      left, top, bottom = strip.call(rows.call(:left)), strip.call(rows.call(:above)), strip.call(rows.call(:below))
      free_w = PAPER_W - 2 * MARGIN - left - w - 4.0
      free_h = PAPER_H - 2 * MARGIN - TITLE_H - top - bottom - h
      return nil if free_w < 0 || free_h < 0
      x0 = MARGIN + left + free_w / 2
      y0 = MARGIN + top + free_h / 2
      px = ->(u) { x0 + (u - box[0]) / MM / scale }
      py = ->(z) { y0 + (box[3] - z) / MM / scale }
      lines = dims.map do |d|
        if d.dir == :h
          line = case d.side
                 when :below then y0 + h + GAP + d.row * step
                 when :above then y0 - GAP - d.row * step
                 else py.call(d.from) + d.row
                 end
          { p1: [px.call(d.a), py.call(d.ta)], p2: [px.call(d.b), py.call(d.tb)], q1: [px.call(d.a), line], q2: [px.call(d.b), line], length: d.b - d.a }
        else
          line = d.side == :post ? px.call(d.from) + d.row : x0 - GAP - d.row * step
          { p1: [px.call(d.ta), py.call(d.a)], p2: [px.call(d.tb), py.call(d.b)], q1: [line, py.call(d.a)], q2: [line, py.call(d.b)], length: d.b - d.a }
        end
      end
      { scale: scale, viewport: [x0, y0, w, h], lines: lines }
    end

    # ---- SketchUp ---------------------------------------------------------

    # Corner points in model space. Joints are nested components: left out for
    # the timber itself (nested: false), included for the size of the drawing.
    def points_of(definition, tr, nested, out = [])
      definition.entities.each do |e|
        case e
        when Sketchup::Edge
          out << e.start.position.transform(tr) << e.end.position.transform(tr)
        when Sketchup::ComponentInstance, Sketchup::Group
          points_of(e.definition, tr * e.transformation, true, out) if nested && shown?(e)
        end
      end
      out
    end

    # Visible in the current scene: not hidden, tag (and tag folders) on.
    def shown?(e)
      return false unless e.visible? && e.layer.visible?
      folder = e.layer.respond_to?(:folder) ? e.layer.folder : nil
      while folder
        return false unless folder.visible?
        folder = folder.folder
      end
      true
    end

    def container?(e)
      e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group)
    end

    # The timbers in these entities; a group that only holds timbers is opened.
    def timbers_in(entities, parent = nil, root = nil)
      entities.select { |e| container?(e) && shown?(e) }.flat_map do |e|
        tr = parent ? parent * e.transformation : e.transformation
        inside = e.definition.entities
        if inside.none? { |x| x.is_a?(Sketchup::Edge) } && inside.any? { |x| container?(x) }
          timbers_in(inside.to_a, tr, root || e)
        else
          [Timber.new(e, tr, root || e)]
        end
      end
    end

    def body_points(timber)
      points_of(timber.inst.definition, timber.tr, false)
    end

    # "To the right" on paper: along the lying timber that runs most across the
    # current view.
    def right_axis(timbers, camera)
      best = nil
      timbers.each do |b|
        edge = b.inst.definition.entities.grep(Sketchup::Edge).max_by(&:length)
        next unless edge
        v = edge.start.position.transform(b.tr).vector_to(edge.end.position.transform(b.tr))
        next if v.length == 0
        v.normalize!
        next if v.z.abs > 0.02
        across = v.dot(camera.xaxis)
        best = [across.abs, across < 0 ? v.reverse : v] if best.nil? || across.abs > best[0]
      end
      v = best && best[0] > 0.5 ? best[1] : camera.xaxis
      v = Geom::Vector3d.new(v.x, v.y, 0)
      v.normalize!
      v
    end

    def flat_points(points, right)
      points.map { |p| [p.x * right.x + p.y * right.y, p.z.to_f] }
    end

    def depths(points, away)
      points.map { |p| p.x * away.x + p.y * away.y }.minmax
    end

    # Of everything visible: the timbers that form the front bent, and the timbers
    # that run away from the viewer (purlins, joists) and touch it. cut = depth of
    # the active section plane; whatever lies before it is cut away.
    def front_bent(timbers, right, cut)
      away = Z_AXIS.cross(right)
      through = []
      flat = timbers.map do |b|
        pts = body_points(b)
        next if pts.empty?
        d = depths(pts, away)
        next if cut && d[1] < cut + TOUCH
        # runs away from the viewer (purlin, plate): says nothing about the bent
        if d[1] - d[0] > MAX_SIZE
          through << [d, b]
          next
        end
        front = flat_points(pts, right)
        kind = make_bar(front).kind
        kind = :other if runs_away?(kind, front, pts.map { |p| p.x * away.x + p.y * away.y })
        [d, b, kind]
      end.compact.sort_by { |d, _b, _k| d[0] }
      groups = []
      back = nil
      flat.each do |item|
        if back.nil? || item[0][0] > back + 10 * TOUCH
          groups << []
          back = item[0][1]
        end
        back = [back, item[0][1]].max
        groups[-1] << item
      end
      bent = groups.find { |g| g.count { |x| x[2] == :post } > 1 && g.any? { |x| x[2] == :beam } }
      front = bent || groups.first || []
      return [] if front.empty?
      near = front.map { |x| x[0][0] }.min - 10 * TOUCH
      far  = front.map { |x| x[0][1] }.max + 10 * TOUCH
      front.map { |x| x[1] } + through.select { |d, _b| d[0] < far && d[1] > near }.map(&:last)
    end

    def section_depth(model, right)
      plane = model.entities.active_section_plane
      return nil unless plane
      a, b, c, d = plane.get_plane
      away = Z_AXIS.cross(right)
      len = Math.sqrt(a * a + b * b + c * c)
      facing = (a * away.x + b * away.y) / len
      facing.abs > 0.95 ? -d / len / facing : nil
    end

    def analyse(timbers, right)
      away = Z_AXIS.cross(right) # away from the viewer
      bars = []
      all = []
      depth = []
      warnings = []
      timbers.each do |b|
        pts = body_points(b)
        next if pts.empty?
        everything = points_of(b.inst.definition, b.tr, true)
        all.concat(flat_points(everything, right))
        depth.concat(depths(everything, away))
        pd = depths(pts, away)
        front = flat_points(pts, right)
        bar = make_bar(front)
        bar.deep = pd
        # seen on their end (purlins, joists): marks on the timbers they join,
        # not measured themselves; that is for a view from the side
        if pd[1] - pd[0] > 1.5 * [bar.u2 - bar.u1, bar.z2 - bar.z1].max
          bar.kind = :end
          bars << bar if [bar.u2 - bar.u1, bar.z2 - bar.z1].max < MAX_SIZE
          next
        end
        deep = pts.map { |p| p.x * away.x + p.y * away.y }
        next if runs_away?(bar.kind, front, deep) # also only drawn
        bars << bar
        off = drift(bar.kind, front, deep)
        if off > MAX_DRIFT
          warnings << format(t(:leaning), label(b), (off / MM).round(1))
        elsif bar.kind == :other && [bar.u2 - bar.u1, bar.z2 - bar.z1].min < MAX_SIZE
          warnings << format(t(:unknown), label(b))
        end
      end
      warnings.unshift(t(:no_beam)) if bars.none? { |b| b.kind == :beam }
      us = all.map(&:first)
      zs = all.map(&:last)
      { bars: bars, box: [us.min, us.max, zs.min, zs.max], depth: depth.minmax, away: away, warnings: warnings }
    end

    def label(timber)
      timber.inst.name.to_s.empty? ? timber.inst.definition.name : timber.inst.name
    end

    # Yes = make the drawing anyway.
    def accepted?(warnings)
      return true if warnings.empty?
      all = warnings.tally.map { |text, n| n > 1 ? "#{text} (#{n}x)" : text }
      lines = all.first(8)
      lines << format(t(:more), all.size - 8) if all.size > 8
      UI.messagebox(format(t(:check), lines.map { |l| "- #{l}" }.join("\n")), MB_YESNO) == IDYES
    end

    # Saves a copy of the model with only these timbers and one straight scene.
    # Everything is rolled back afterwards. Returns the LayOut scene number.
    def export_copy(model, instances, info, right, file, name)
      view = model.active_view
      old = view.camera
      keep_cam = Sketchup::Camera.new(old.eye, old.target, old.up, old.perspective?)
      old.perspective? ? keep_cam.fov = old.fov : keep_cam.height = old.height
      keep_page = model.pages.selected_page
      options = { 'DrawHorizon' => false, 'DrawGround' => false, 'DisplaySketchAxes' => false, 'DisplayFog' => false,
                  'BackgroundColor' => 'white' }
      keep_options = {}
      shadows = model.shadow_info['DisplayShadows']
      section = model.entities.active_section_plane
      page = nil
      index = nil
      started = model.start_operation('Scene to LayOut', true)
      begin
        options.each do |k, v|
          keep_options[k] = model.rendering_options[k]
          model.rendering_options[k] = v
        end
        model.shadow_info['DisplayShadows'] = false
        model.entities.active_section_plane = nil if section
        others = model.entities.to_a.reject { |e| instances.include?(e) || e.is_a?(Sketchup::SectionPlane) }
        others.each { |e| e.erase! if e.valid? }
        model.definitions.purge_unused
        model.selection.clear

        b = info[:box]
        u = (b[0] + b[1]) / 2
        d = (info[:depth][0] + info[:depth][1]) / 2
        away = info[:away]
        target = Geom::Point3d.new(right.x * u + away.x * d, right.y * u + away.y * d, (b[2] + b[3]) / 2)
        dist = (info[:depth][1] - info[:depth][0]) + 1000
        eye = target.offset(away.reverse, dist)
        camera = Sketchup::Camera.new(eye, target, Z_AXIS, false)
        camera.height = (b[3] - b[2]) * 1.2
        view.camera = camera
        page = model.pages.add(name)
        page.transition_time = 0
        index = model.pages.to_a.index(page) + 1
        index = nil unless model.save_copy(file)
      ensure
        model.pages.erase(page) if page && page.valid?
        model.abort_operation if started
        keep_options.each { |k, v| model.rendering_options[k] = v }
        model.shadow_info['DisplayShadows'] = shadows
        model.entities.active_section_plane = section if section && section.valid?
        model.pages.selected_page = keep_page if keep_page && keep_page.valid?
        view.camera = keep_cam
      end
      index
    end

    # ---- LayOut -----------------------------------------------------------

    def pt(xy)
      Geom::Point2d.new(xy[0] * MM, xy[1] * MM)
    end

    def drawing_layer(doc)
      doc.layers.each { |l| return l unless l.locked? || l.shared? }
      doc.layers.add('Gebinten')
    end

    # The two points of a dimension can lie at different distances from the
    # dimension line. LayOut would then measure along the slope, so both start as
    # far away as the farthest one; an offset shortens the other extension line.
    def add_dimension(doc, layer, page, line, scale)
      reach = ->(p, q) { Math.hypot(q[0] - p[0], q[1] - p[1]) }
      r1 = reach.call(line[:p1], line[:q1])
      r2 = reach.call(line[:p2], line[:q2])
      far, p, q = r1 >= r2 ? [r1, line[:p1], line[:q1]] : [r2, line[:p2], line[:q2]]
      shift = [p[0] - q[0], p[1] - q[1]]
      p1 = pt([line[:q1][0] + shift[0], line[:q1][1] + shift[1]])
      p2 = pt([line[:q2][0] + shift[0], line[:q2][1] + shift[1]])
      off = far * MM
      dim = Layout::LinearDimension.new(p1, p2, off)
      e = dim.start_extent_point
      wrong_side = Math.hypot(e.x - line[:q1][0] * MM, e.y - line[:q1][1] * MM) > off
      dim = Layout::LinearDimension.new(p1, p2, -off) if wrong_side
      dim.start_offset_length = (far - r1) * MM
      dim.end_offset_length = (far - r2) * MM
      doc.add_entity(dim, layer, page)
      dim.auto_scale = false
      dim.scale = 1.0 / scale
      style_dimension(dim)
      dim
    end

    # A new LayOut document is in inches; the dimensions follow it unless they
    # have their own units, so set both.
    def use_centimeters(doc)
      d = Layout::Document
      doc.units = d::DECIMAL_CENTIMETERS unless doc.units == d::DECIMAL_CENTIMETERS
      doc.precision = 0.01
    rescue StandardError => e
      puts "Gebint: document units not set (#{e.message})" # check_page looks at the result
    end

    def centimeters?(dim)
      style = dim.style
      text = style.get_sub_style(Layout::Style::DIMENSION_TEXT)
      units = (text && text.dimension_units) || style.dimension_units
      !units.nil? && units[0] == Layout::Style::DECIMAL_CENTIMETERS
    end

    # Every part on its own: if one is refused, the others still get their style.
    # The units come last and are the only part that matters for the numbers.
    def style_dimension(dim)
      s = Layout::Style
      red = Sketchup::Color.new(255, 0, 0)
      [s::DIMENSION_LINE, s::DIMENSION_START_EXTENSION_LINE, s::DIMENSION_END_EXTENSION_LINE].each do |part|
        change_style(dim, part) do |sub|
          sub.stroke_color = red
          sub.stroke_width = 0.5
        end
      end
      change_style(dim, s::DIMENSION_LINE) do |sub|
        sub.start_arrow_type = s::ARROW_T
        sub.end_arrow_type = s::ARROW_T
      end
      change_style(dim, s::DIMENSION_TEXT) do |sub|
        sub.font_size = 7.0
        sub.text_color = Sketchup::Color.new(0, 0, 0)
      end
      change_style(dim, s::DIMENSION_TEXT) do |sub|
        sub.dimension_vertical_alignment = s::DIMENSION_TEXT_ABOVE
        sub.dimension_rotation_alignment = s::DIMENSION_TEXT_PARALLEL
      end
      change_style(dim, s::DIMENSION_TEXT) { |sub| sub.set_dimension_units(s::DECIMAL_CENTIMETERS, 0.01) }
      change_style(dim, nil) { |all| all.set_dimension_units(s::DECIMAL_CENTIMETERS, 0.01) } unless centimeters?(dim)
    end

    def change_style(dim, part)
      style = dim.style
      sub = part ? style.get_sub_style(part) : style
      yield sub
      style.set_sub_style(part, sub) if part
      dim.style = style
    rescue StandardError => e
      puts "Gebint: dimension style not applied (#{e.message})"
      (@style_errors ||= []) << e.message
    end

    # Reads the finished page back from LayOut: does every dimension line have the
    # length it has in the model, and does the drawing lie exactly under them?
    # Returns the problems found.
    def check_page(viewport, dims, plan, info, right)
      problems = []
      wrong = dims.zip(plan[:lines]).count do |dim, line|
        a = dim.start_extent_point
        b = dim.end_extent_point
        dim.custom_text? || (Math.hypot(b.x - a.x, b.y - a.y) / dim.scale - line[:length]).abs > 0.1 * MM
      end
      problems << format(t(:bad_dims), wrong) if wrong > 0
      inches = dims.count { |dim| !centimeters?(dim) }
      problems << format(t(:bad_units), inches) if inches > 0

      u1, u2, z1, z2 = info[:box]
      x, y, w, h = plan[:viewport]
      away = info[:away]
      deep = info[:depth][0]
      corners = [[u1, z1, x, y + h], [u2, z1, x + w, y + h], [u1, z2, x, y], [u2, z2, x + w, y]]
      shift = corners.map do |u, z, px, py|
        p = viewport.model_to_paper_point(Geom::Point3d.new(right.x * u + away.x * deep, right.y * u + away.y * deep, z))
        Math.hypot(p.x / MM - px, p.y / MM - py)
      end.max
      problems << format(t(:bad_drawing), shift.round(1)) if shift > MAX_SHIFT
      problems
    rescue StandardError => e
      puts "Gebint: check failed (#{e.class}: #{e.message})"
      (problems || []) << t(:not_checked)
    end

    # One line of text in the bottom right corner, so a print shows what it is.
    def add_label(doc, layer, page, string, size, bold, bottom)
      text = Layout::FormattedText.new(string, pt([PAPER_W - MARGIN, bottom]), Layout::FormattedText::ANCHOR_TYPE_BOTTOM_RIGHT)
      begin
        style = text.style(0)
        style.font_size = size
        style.text_bold = bold
        text.apply_style(style)
      rescue StandardError => e
        puts "Gebint: label style not applied (#{e.message})" # the text itself is fine
      end
      doc.add_entity(text, layer, page)
    end

    def fill_page(doc, page, skp, scene, plan, name, info, right, project)
      layer = drawing_layer(doc)
      x, y, w, h = plan[:viewport]
      pad = 3.0 # so the outer lines are not cut off
      bounds = Geom::Bounds2d.new((x - pad) * MM, (y - pad) * MM, (w + 2 * pad) * MM, (h + 2 * pad) * MM)
      viewport = Layout::SketchUpModel.new(skp, bounds)
      viewport.current_scene = scene
      doc.add_entity(viewport, layer, page)
      viewport.perspective = false if viewport.perspective?
      viewport.scale = 1.0 / plan[:scale]
      viewport.preserve_scale_on_resize = true
      viewport.render_mode = Layout::SketchUpModel::HYBRID_RENDER
      viewport.render if viewport.render_needed?
      @style_errors = []
      dims = plan[:lines].map { |line| add_dimension(doc, layer, page, line, plan[:scale]) }

      add_label(doc, layer, page, name, 18.0, true, PAPER_H - MARGIN - 5.5)
      add_label(doc, layer, page, "#{project}   1:#{plan[:scale]}   #{Time.now.strftime('%d-%m-%Y')}", 10.0, false, PAPER_H - MARGIN)
      check_page(viewport, dims, plan, info, right)
    end

    # ---- command ----------------------------------------------------------

    def free_file(folder, name)
      file = File.join(folder, "#{name}.skp")
      n = 1
      # A new name every time: LayOut keeps showing its old copy of a file it
      # already knows (SketchUp/api-issue-tracker#589).
      file = File.join(folder, "#{name} (#{n += 1}).skp") while File.exist?(file)
      file
    end

    def send_to_layout
      model = Sketchup.active_model
      return UI.messagebox(t(:save_first)) if model.path == ''
      return UI.messagebox(t(:inside)) if model.active_path
      camera = model.active_view.camera
      picked = model.selection.to_a.select { |e| container?(e) }
      timbers = timbers_in(picked)
      by_scene = timbers.size < 2 # one timber selected by accident does not count
      timbers = timbers_in(model.entities.to_a) if by_scene
      return UI.messagebox(t(:select)) if timbers.empty?
      right = right_axis(timbers, camera)
      if by_scene
        return UI.messagebox(t(:look)) if camera.direction.dot(Z_AXIS.cross(right)) < 0.95
        timbers = front_bent(timbers, right, section_depth(model, right))
        return UI.messagebox(t(:select)) if timbers.empty?
      end
      roots = timbers.map(&:root).uniq
      # what is drawn: a group is saved whole, so take all timbers in it
      timbers = timbers_in(roots)

      scene_name = by_scene && model.pages.selected_page ? model.pages.selected_page.name : nil
      input = UI.inputbox([t(:name), t(:scale)], [scene_name || @last_name || 'Gebint I', t(:auto)], t(:title))
      return unless input
      name = input[0].strip.gsub(%r{[\\/:*?"<>|]}, '-')
      name = 'Gebint' if name.empty?
      wanted = input[1].strip
      auto = wanted.empty? || wanted.casecmp?(t(:auto))
      scale = auto ? nil : wanted.tr(',', '.').to_f
      return UI.messagebox(t(:bad_scale)) if scale && scale < 1
      scale = scale.to_i if scale && scale == scale.to_i

      info = analyse(timbers, right)
      dims = info[:bars].empty? ? nil : dimensions(info[:bars])
      return UI.messagebox(t(:no_posts)) unless dims
      plan = place(info[:box], dims, scale)
      return UI.messagebox(format(t(:too_big), scale || SCALES.last)) unless plan
      # with a scene this was checked above, with a selection the view is free
      info[:warnings].unshift(t(:view)) if camera.direction.dot(info[:away]) < 0.95
      return unless accepted?(info[:warnings])

      base = File.dirname(model.path.tr('\\', '/'))
      layout_file = File.join(base, "#{model.title} - gebinten.layout")
      old_page = nil
      begin
        if File.exist?(layout_file)
          doc = Layout::Document.open(layout_file)
          doc.save # fails when it is open in LayOut
          doc.pages.each { |p| old_page = p if p.name == name }
          return if old_page && UI.messagebox(format(t(:overwrite), name), MB_YESNO) != IDYES
          page = doc.pages.add(name)
        else
          doc = Layout::Document.new
          doc.page_info.width = PAPER_W * MM
          doc.page_info.height = PAPER_H * MM
          page = doc.pages.first
          page.name = name
        end
      rescue ArgumentError => e
        puts "Gebint: #{e.message}"
        return UI.messagebox(t(:locked))
      end

      use_centimeters(doc)
      folder = File.join(base, 'gebinten')
      Dir.mkdir(folder) unless File.directory?(folder)
      skp = free_file(folder, name)
      scene = export_copy(model, roots, info, right, skp, name)
      model.selection.add(picked.select(&:valid?)) if picked.any?
      return UI.messagebox(t(:copy_failed)) unless scene

      problems = fill_page(doc, page, skp, scene, plan, name, info, right, model.title)
      doc.pages.remove(old_page) if old_page
      doc.pages.initial = page # open on this page, not on the one viewed last
      begin
        doc.save(layout_file)
      rescue ArgumentError => e
        puts "Gebint: #{e.message}"
        return UI.messagebox(t(:locked))
      end
      @last_name = name
      message = format(t(:done), name, plan[:scale], layout_file)
      message += "\n\n" + format(t(:bad_page), problems.join("\n")) if problems.any?
      message += "\n\n" + format(t(:bad_style), @style_errors.uniq.first(2).join('; ')) if @style_errors.any?
      message += "\n\n" + t(:open)
      UI.openURL(CB_TF::TimberListXlsx.file_url(layout_file)) if UI.messagebox(message, MB_YESNO) == IDYES
    rescue StandardError => e
      puts "Gebint: #{e.class}: #{e.message}\n  #{e.backtrace.first(8).join("\n  ")}"
      UI.messagebox("#{t(:error)}\n#{e.message}")
    end

    def add_menu_items(menu)
      menu.add_item(t(:menu)) { send_to_layout }
    end
  end
end
