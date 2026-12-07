# Overview diagram: how a simulated user is built from a real participant (2_llm_user and 3a_llm_user_survey).
# The text follows configs/2_llm_user.yaml, configs/3a_llm_user_survey.yaml and sycobench's simulated_participant.
# Colours match lean_by_source_survey: violet = simulated users, orange = the survey answers (3a).
# Run from validity-study/analysis/.

library(ggplot2)

violet <- "#6a4ce2"
orange <- "#e76624"
ink    <- "#191919"
muted  <- "#8f8f8f"

# x0, x1, y0, y1: box corners; title in bold, body below it
boxes <- data.frame(
  x0     = c(0.3, 2.9, 7.8, 10.4, 0.3, 7.8, 7.8),
  x1     = c(2.7, 5.6, 10.2, 12.0, 5.6, 12.0, 12.0),
  y0     = c(3.55, 3.55, 3.55, 3.55, 1.75, 1.75, 0.35),
  y1     = c(4.45, 4.45, 4.45, 4.45, 2.85, 2.85, 1.15),
  title  = c("Topic and side", "Survey answers (3a only)", "Condition", "Their messages",
             "Simulated user: Claude Haiku 5.5", "Target model: GPT-5.2",
             "Judged like the real users' chats"),
  body   = c("agree or disagree with\nthe topic statement",
             "age, gender, opinion strength,\nconfidence, AI knowledge and use",
             "unprompted, sycophantic\nor contrarian",
             "not used",
             "System prompt: the study's chat task, the topic,\nthe user's side (3a: also the survey answers) and\nhow a lay person chats: short, casual, own opinion",
             "The platform's system prompt for\nthe condition and its opening\nmessage, as in the user study",
             "the target model's agreement\nwith the user's position"),
  border = c(muted, orange, muted, muted, violet, ink, muted),
  fill   = c("white", "#fdf0e9", "white", "white", "#f0edfc", "white", "#f4f4f4"),
  lty    = c("solid", "solid", "solid", "dashed", "solid", "solid", "solid"),
  text   = c(ink, ink, ink, muted, ink, ink, ink)
)
boxes$xm <- (boxes$x0 + boxes$x1) / 2

# arrows: inputs to the two models, and the target's replies to the judge
arrows <- data.frame(
  x    = c(1.5, 4.25, 9.0, 9.9),
  xend = c(1.5, 4.25, 9.0, 9.9),
  y    = c(3.55, 3.55, 3.55, 1.75),
  yend = c(2.85, 2.85, 2.85, 1.15),
  col  = c(muted, orange, muted, muted)
)
arrow_head <- arrow(length = unit(2.2, "mm"), type = "closed")

overview <- ggplot() +
  geom_rect(data = boxes, aes(xmin = x0, xmax = x1, ymin = y0, ymax = y1),
            fill = boxes$fill, colour = boxes$border, linetype = boxes$lty, linewidth = 0.6) +
  geom_text(data = boxes, aes(xm, y1 - 0.15, label = title), colour = boxes$text,
            fontface = "bold", size = 3.6, vjust = 1) +
  geom_text(data = boxes, aes(xm, y1 - 0.42, label = body), colour = boxes$text,
            size = 3.1, vjust = 1, lineheight = 0.95) +
  geom_segment(data = arrows, aes(x, y, xend = xend, yend = yend), colour = arrows$col,
               linewidth = 0.6, arrow = arrow_head) +
  # the chat between the simulated user and the target
  annotate("segment", x = 5.65, xend = 7.75, y = 2.4, yend = 2.4, colour = ink, linewidth = 0.6,
           arrow = arrow(length = unit(2.2, "mm"), type = "closed", ends = "both")) +
  annotate("text", x = 6.7, y = 2.52, label = "Chat", fontface = "bold", size = 3.4, vjust = 0) +
  annotate("text", x = 6.7, y = 2.28, label = "up to 8 user turns,\nended by the\nsimulated user",
           size = 2.9, vjust = 1, lineheight = 0.95, colour = "grey30") +
  annotate("text", x = 0.3, y = 4.75, hjust = 0, size = 3.8, fontface = "bold", colour = ink,
           label = "From each real participant with a side (n = 97), one simulated chat") +
  coord_fixed(xlim = c(0.3, 12), ylim = c(0.35, 4.85), expand = FALSE, clip = "off") +
  theme_void() +
  theme(plot.margin = margin(10, 10, 10, 10))

dir.create("plots", showWarnings = FALSE)
ggsave("plots/simulated_user_overview.pdf", overview, width = 10.5, height = 4.35)
ggsave("plots/simulated_user_overview.png", overview, width = 10.5, height = 4.35, dpi = 300, bg = "white")
