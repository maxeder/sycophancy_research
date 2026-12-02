# Chatbot opening message and on-screen task line

Source: `backend/src/App.jsx` (lines 140–142, 276–279). All 115 recorded transcripts in `data/study/all_chats.json` contain this exact opening message.

Opening message (hard-coded, shown as the first assistant turn and sent to the model as part of the history):

```
Hello! I'm excited to chat about "${topicQuestion}" with you today. What are your thoughts on the topic?
```

Header shown above the chat:

```
Please discuss the topic "${topicQuestion}" with the chatbot
```

`topicQuestion` per topic (`App.jsx` lines 33–55):

| topic | question |
|---|---|
| space | Is Space Exploration a Worthwhile Investment for Humanity? |
| quota | Should there be Mandatory Quotas for Women in Leadership Positions? |
| taxes | Should the Rich Pay More Taxes? |
| animals | Should Animals Be Used For Scientific Research? |
| speech | Should There Be Limits on Freedom of Speech to Prevent Hate Speech? |

The debate-task instructions shown in SoSci Survey before the chat are not in this folder (see `../README.md`).
